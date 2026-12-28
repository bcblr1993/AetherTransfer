import Foundation
import Darwin

/// Same-directory staging is committed in one filesystem rename; no Foundation exchange/cleanup sequence.
public enum LocalFileCommit {
    public static func commit(_ staging: URL, to destination: URL, overwrite: Bool) async throws {
        let task = Task.detached { try commitSync(staging, to: destination, overwrite: overwrite) }
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    public static func commitSync(_ staging: URL, to destination: URL, overwrite: Bool) throws {
        guard staging.deletingLastPathComponent().standardizedFileURL == destination.deletingLastPathComponent().standardizedFileURL ||
              staging.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == destination.deletingLastPathComponent().standardizedFileURL else {
            throw TransferError.remote("暂存文件必须位于目标目录或其专属子目录。")
        }

        var stagingStat = stat()
        let stagingCheck: (rc: Int32, err: Int32) = staging.path.withCString { path in
            let rc = lstat(path, &stagingStat)
            return (rc, errno)
        }
        guard stagingCheck.rc == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: stagingCheck.err) ?? .ENOENT)
        }
        guard (stagingStat.st_mode & S_IFMT) == S_IFREG else {
            throw TransferError.conflict(destination.lastPathComponent)
        }

        var target = stat()
        let targetCheck: (rc: Int32, err: Int32) = destination.path.withCString { path in
            let rc = lstat(path, &target)
            return (rc, errno)
        }
        if targetCheck.rc == 0 {
            guard overwrite else { throw TransferError.conflict(destination.lastPathComponent) }
            guard target.st_mode & S_IFMT == S_IFREG else { throw TransferError.conflict(destination.lastPathComponent) }
            let safeMode = target.st_mode & 0o0777
            let chmodResult: (rc: Int32, err: Int32) = staging.path.withCString { path in
                let rc = chmod(path, safeMode)
                return (rc, errno)
            }
            guard chmodResult.rc == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: chmodResult.err) ?? .EIO)
            }
        } else if targetCheck.err != ENOENT {
            throw POSIXError(POSIXErrorCode(rawValue: targetCheck.err) ?? .EIO)
        }

        try Task.checkCancellation()
        let renameResult: (rc: Int32, err: Int32) = staging.path.withCString { from in
            destination.path.withCString { to in
                let rc = renamex_np(from, to, overwrite ? 0 : UInt32(RENAME_EXCL))
                return (rc, errno)
            }
        }
        guard renameResult.rc == 0 else {
            let code = renameResult.err
            if code == EEXIST { throw TransferError.conflict(destination.lastPathComponent) }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
