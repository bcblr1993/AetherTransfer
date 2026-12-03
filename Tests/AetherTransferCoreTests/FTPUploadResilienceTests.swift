import CTransfer
import Darwin
import Foundation
import XCTest
@testable import AetherTransferCore

final class LoopbackMockFTPServer: @unchecked Sendable {
    enum EPSVBehavior: Sendable {
        case accept
        case resetControlSocket
    }

    struct Config: Sendable {
        var epsvBehavior: EPSVBehavior = .accept
        var failDotfileSTORWithReset: Bool = false
        var failDotfileSTORWith550: Bool = false
        var directSTORChunkDelayMicroseconds: useconds_t = 0
    }

    private let lock = NSLock()
    private var config: Config
    private var listenFD: Int32 = -1
    private var acceptThread: Thread?
    private var stopped = false
    private var vfs: [String: Data] = [:]
    private var commands: [String] = []
    private var deletedPaths: [String] = []
    private var listCount = 0
    private var activeClientFDs: Set<Int32> = []
    public private(set) var port: Int = 0

    init(config: Config = Config(), initialFiles: [String: Data] = [:]) {
        self.config = config
        self.vfs = initialFiles
    }

    func start() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &addrLen)
            }
        }
        self.port = Int(UInt16(bigEndian: boundAddr.sin_port))
        self.listenFD = fd

        let thread = Thread { [weak self] in
            self?.acceptLoop()
        }
        thread.start()
        self.acceptThread = thread
    }

    func stop() {
        lock.lock()
        stopped = true
        let lfd = listenFD
        listenFD = -1
        let fds = activeClientFDs
        activeClientFDs.removeAll()
        lock.unlock()

        if lfd >= 0 { Darwin.close(lfd) }
        for cfd in fds { Darwin.close(cfd) }
    }

    deinit {
        stop()
    }

    func recordedCommands() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return commands
    }

    func recordedListCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return listCount
    }

    func recordedDeletedPaths() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return deletedPaths
    }

    func fileData(named name: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return vfs[Self.normalizeName(name)]
    }

    func allFileNames() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return vfs.keys.sorted()
    }

    private static func normalizeName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix("/") { s.removeFirst() }
        return s
    }

    private func isStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func acceptLoop() {
        while !isStopped() {
            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFD, $0, &len)
                }
            }
            if cfd < 0 { break }
            lock.lock()
            activeClientFDs.insert(cfd)
            lock.unlock()
            Thread.detachNewThread { [weak self] in
                self?.handleControlConnection(cfd)
            }
        }
    }

    private func sendLine(_ fd: Int32, _ text: String) {
        let data = Data((text + "\r\n").utf8)
        _ = data.withUnsafeBytes { ptr in
            Darwin.send(fd, ptr.baseAddress, ptr.count, 0)
        }
    }

    private func resetAndClose(_ fd: Int32) {
        var l = linger(l_onoff: 1, l_linger: 0)
        setsockopt(fd, SOL_SOCKET, SO_LINGER, &l, socklen_t(MemoryLayout<linger>.size))
        Darwin.close(fd)
    }

    private func openDataListener() -> (fd: Int32, port: Int)? {
        let dfd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard dfd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(dfd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(dfd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard ok == 0, Darwin.listen(dfd, 4) == 0 else {
            Darwin.close(dfd)
            return nil
        }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(dfd, $0, &len)
            }
        }
        return (dfd, Int(UInt16(bigEndian: bound.sin_port)))
    }

    private func handleControlConnection(_ cfd: Int32) {
        var dataListenFD: Int32 = -1
        var pendingRenameFrom: String?
        var resumeOffset: Int64 = 0
        var shouldReset = false

        defer {
            if dataListenFD >= 0 { Darwin.close(dataListenFD) }
            lock.lock()
            activeClientFDs.remove(cfd)
            lock.unlock()
            if shouldReset {
                resetAndClose(cfd)
            } else {
                Darwin.close(cfd)
            }
        }

        sendLine(cfd, "220 Loopback Mock FTP Ready")
        var readBuffer = Data()
        var buf = [UInt8](repeating: 0, count: 4096)

        while !isStopped() {
            while let nlIndex = readBuffer.firstIndex(of: 0x0A) {
                let lineData = readBuffer.subdata(in: 0..<nlIndex)
                readBuffer.removeSubrange(0...nlIndex)
                let rawLine = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if rawLine.isEmpty { continue }

                lock.lock()
                commands.append(rawLine)
                let currentConfig = config
                lock.unlock()

                let parts = rawLine.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                let verb = parts.first.map { $0.uppercased() } ?? ""
                let arg = parts.count > 1 ? String(parts[1]) : ""

                switch verb {
                case "USER":
                    sendLine(cfd, "331 Password required")
                case "PASS":
                    sendLine(cfd, "230 Logged in")
                case "SYST":
                    sendLine(cfd, "215 UNIX Type: L8")
                case "FEAT":
                    sendLine(cfd, "211-Features:\r\n UTF8\r\n REST STREAM\r\n SIZE\r\n211 End")
                case "OPTS":
                    sendLine(cfd, "200 OK")
                case "PWD", "XPWD":
                    sendLine(cfd, "257 \"/\" is current directory")
                case "CWD", "XCWD":
                    sendLine(cfd, "250 Directory changed")
                case "TYPE":
                    sendLine(cfd, "200 Type set")
                case "SIZE":
                    let name = Self.normalizeName(arg)
                    lock.lock()
                    let existing = vfs[name]
                    lock.unlock()
                    if let existing {
                        sendLine(cfd, "213 \(existing.count)")
                    } else {
                        sendLine(cfd, "550 File not found")
                    }
                case "MDTM":
                    sendLine(cfd, "550 No MDTM")
                case "REST":
                    resumeOffset = Int64(arg) ?? 0
                    sendLine(cfd, "350 Restarting at \(resumeOffset)")
                case "EPSV":
                    switch currentConfig.epsvBehavior {
                    case .resetControlSocket:
                        shouldReset = true
                        return
                    case .accept:
                        if dataListenFD >= 0 { Darwin.close(dataListenFD) }
                        guard let listener = openDataListener() else {
                            sendLine(cfd, "425 Can't open data connection")
                            continue
                        }
                        dataListenFD = listener.fd
                        sendLine(cfd, "229 Entering Extended Passive Mode (|||\(listener.port)|)")
                    }
                case "PASV":
                    if dataListenFD >= 0 { Darwin.close(dataListenFD) }
                    guard let listener = openDataListener() else {
                        sendLine(cfd, "425 Can't open data connection")
                        continue
                    }
                    dataListenFD = listener.fd
                    let hi = listener.port >> 8
                    let lo = listener.port & 0xFF
                    sendLine(cfd, "227 Entering Passive Mode (127,0,0,1,\(hi),\(lo))")
                case "LIST", "NLST":
                    lock.lock()
                    listCount += 1
                    let snapshot = vfs
                    lock.unlock()
                    guard dataListenFD >= 0 else {
                        sendLine(cfd, "425 Use PASV/EPSV first")
                        continue
                    }
                    sendLine(cfd, "150 Opening ASCII mode data connection")
                    var dAddr = sockaddr_in()
                    var dLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let dfd = withUnsafeMutablePointer(to: &dAddr) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.accept(dataListenFD, $0, &dLen)
                        }
                    }
                    Darwin.close(dataListenFD)
                    dataListenFD = -1
                    if dfd >= 0 {
                        let listing = snapshot.keys.sorted().map { key in
                            let size = snapshot[key]?.count ?? 0
                            return "-rw-r--r-- 1 fixture fixture \(size) Jan  1 00:00 \(key)"
                        }.joined(separator: "\r\n")
                        if !listing.isEmpty {
                            let bytes = Data((listing + "\r\n").utf8)
                            _ = bytes.withUnsafeBytes { ptr in
                                Darwin.send(dfd, ptr.baseAddress, ptr.count, 0)
                            }
                        }
                        Darwin.close(dfd)
                    }
                    sendLine(cfd, "226 Transfer complete")
                case "STOR", "APPE":
                    let name = Self.normalizeName(arg)
                    let isDotfile = (name as NSString).lastPathComponent.hasPrefix(".")
                    if isDotfile && currentConfig.failDotfileSTORWith550 {
                        if dataListenFD >= 0 { Darwin.close(dataListenFD); dataListenFD = -1 }
                        sendLine(cfd, "550 Dotfiles not permitted")
                        continue
                    }
                    guard dataListenFD >= 0 else {
                        sendLine(cfd, "425 Use PASV/EPSV first")
                        continue
                    }
                    sendLine(cfd, "150 Opening data connection")
                    var dAddr = sockaddr_in()
                    var dLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let dfd = withUnsafeMutablePointer(to: &dAddr) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.accept(dataListenFD, $0, &dLen)
                        }
                    }
                    Darwin.close(dataListenFD)
                    dataListenFD = -1
                    guard dfd >= 0 else {
                        sendLine(cfd, "425 Data accept failed")
                        continue
                    }
                    if isDotfile && currentConfig.failDotfileSTORWithReset {
                        resetAndClose(dfd)
                        shouldReset = true
                        return
                    }

                    var incoming = Data()
                    var chunk = [UInt8](repeating: 0, count: 4096)
                    var readError = false
                    while !isStopped() {
                        if currentConfig.directSTORChunkDelayMicroseconds > 0 {
                            usleep(currentConfig.directSTORChunkDelayMicroseconds)
                        }
                        let n = Darwin.recv(dfd, &chunk, chunk.count, 0)
                        if n > 0 {
                            incoming.append(contentsOf: chunk[0..<n])
                            lock.lock()
                            var existing = (verb == "APPE" || resumeOffset > 0) ? (vfs[name] ?? Data()) : Data()
                            if verb == "STOR" && resumeOffset > 0 && resumeOffset <= Int64(existing.count) {
                                existing = existing.prefix(Int(resumeOffset))
                            }
                            if verb == "APPE" || resumeOffset > 0 {
                                existing.append(contentsOf: chunk[0..<n])
                                vfs[name] = existing
                                resumeOffset = Int64(existing.count)
                            } else {
                                vfs[name] = incoming
                            }
                            lock.unlock()
                        } else if n == 0 {
                            break
                        } else {
                            readError = true
                            break
                        }
                    }
                    Darwin.close(dfd)
                    if readError || isStopped() {
                        sendLine(cfd, "426 Connection closed; transfer aborted")
                    } else {
                        lock.lock()
                        if vfs[name] == nil {
                            vfs[name] = incoming
                        }
                        lock.unlock()
                        resumeOffset = 0
                        sendLine(cfd, "226 Transfer complete")
                    }
                case "RNFR":
                    pendingRenameFrom = Self.normalizeName(arg)
                    sendLine(cfd, "350 Ready for RNTO")
                case "RNTO":
                    let dst = Self.normalizeName(arg)
                    if let src = pendingRenameFrom {
                        lock.lock()
                        let data = vfs.removeValue(forKey: src)
                        if let data { vfs[dst] = data }
                        lock.unlock()
                        pendingRenameFrom = nil
                        sendLine(cfd, data != nil ? "250 Renamed" : "550 Source not found")
                    } else {
                        sendLine(cfd, "503 Bad sequence")
                    }
                case "DELE":
                    let name = Self.normalizeName(arg)
                    lock.lock()
                    deletedPaths.append(name)
                    let removed = vfs.removeValue(forKey: name)
                    lock.unlock()
                    sendLine(cfd, removed != nil ? "250 Deleted" : "550 File not found")
                case "QUIT":
                    sendLine(cfd, "221 Goodbye")
                    return
                default:
                    sendLine(cfd, "502 Command not implemented")
                }
            }

            let n = Darwin.recv(cfd, &buf, buf.count, 0)
            if n <= 0 { break }
            readBuffer.append(contentsOf: buf[0..<n])
        }
    }
}

final class FTPUploadResilienceTests: XCTestCase {
    func testShouldRetryFTPWithPASVMatrix() {
        let retryable: [Int32] = [7, 11, 14, 15, 52, 55, 56]
        for code in retryable {
            XCTAssertTrue(
                RemoteClient.shouldRetryFTPWithPASV(curlCode: code),
                "Expected curl code \(code) to trigger PASV fallback retry"
            )
        }

        let nonRetryable: [Int32] = [0, 1, 6, 9, 21, 23, 26, 28, 42, 60, 67, 78, -1]
        for code in nonRetryable {
            XCTAssertFalse(
                RemoteClient.shouldRetryFTPWithPASV(curlCode: code),
                "Expected curl code \(code) NOT to trigger PASV fallback retry"
            )
        }
    }

    func testCTransferSetFTPUseEPSVAndPassiveRequestConfiguration() throws {
        XCTAssertNotEqual(at_set_ftp_use_epsv(nil, 1), 0)
        XCTAssertNotEqual(at_set_ascii_mode(nil, 1), 0)

        let rawReq = try XCTUnwrap(at_create("ftp://127.0.0.1:21//test.txt", "u", "p", "", "", ""))
        defer { at_destroy(rawReq) }
        XCTAssertEqual(at_set_ftp_use_epsv(rawReq, 1), 0)
        XCTAssertEqual(at_set_ftp_use_epsv(rawReq, 0), 0)
        XCTAssertEqual(at_set_ascii_mode(rawReq, 1), 0)
        XCTAssertEqual(at_set_ascii_mode(rawReq, 0), 0)

        let passiveProfile = ServerProfile(host: "127.0.0.1", port: 2121, username: "u", protocolKind: .ftp, ftpPassiveMode: true)
        let passiveClient = RemoteClient(profile: passiveProfile, credentials: Credentials(password: "p"))
        let epsvReq = try passiveClient.createConfiguredRequest(path: "/file.bin", mode: 2, useEPSV: true)
        at_destroy(epsvReq)
        let pasvReq = try passiveClient.createConfiguredRequest(path: "/file.bin", mode: 2, useEPSV: false)
        at_destroy(pasvReq)

        let activeProfile = ServerProfile(host: "127.0.0.1", port: 2121, username: "u", protocolKind: .ftp, ftpPassiveMode: false)
        let activeClient = RemoteClient(profile: activeProfile, credentials: Credentials(password: "p"))
        let activeReq = try activeClient.createConfiguredRequest(path: "/file.bin", mode: 2, useEPSV: true)
        at_destroy(activeReq)
    }

    func testCTransferASCIIUploadOmitsFixedSizeAndTranslatesLFToCRLF() throws {
        let server = LoopbackMockFTPServer()
        try server.start()
        defer { server.stop() }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aether-ascii-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let lfContent = (1...25).map { "line-\($0) markdown text" }.joined(separator: "\n") + "\n"
        let localFile = dir.appendingPathComponent("notes.md")
        try Data(lfContent.utf8).write(to: localFile)

        let req = try XCTUnwrap(at_create("ftp://127.0.0.1:\(server.port)//notes.md", "fixture", "fixture", "", "", ""))
        defer { at_destroy(req) }
        XCTAssertEqual(at_set_ascii_mode(req, 1), 0)

        let code = localFile.path.withCString { localPtr in
            "".withCString { cmdPtr in
                at_perform(req, 2, localPtr, cmdPtr, nil, nil)
            }
        }
        XCTAssertEqual(code, 0, String(cString: at_error(req)))
        XCTAssertTrue(server.recordedCommands().contains("TYPE A"))

        let expectedWire = lfContent.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(server.fileData(named: "notes.md"), Data(expectedWire.utf8))
    }

    func testCTransferResumedUploadUsesRemainingByteSize() throws {
        let totalSize = 64 * 1024
        let offset: Int64 = 16 * 1024
        let fullPayload = Data((0..<totalSize).map { UInt8(($0 * 13 + 7) % 256) })

        let server = LoopbackMockFTPServer(initialFiles: ["resume.bin": fullPayload.prefix(Int(offset))])
        try server.start()
        defer { server.stop() }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aether-resume-sz-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let localFile = dir.appendingPathComponent("resume.bin")
        try fullPayload.write(to: localFile)

        let req = try XCTUnwrap(at_create("ftp://127.0.0.1:\(server.port)//resume.bin", "fixture", "fixture", "", "", ""))
        defer { at_destroy(req) }
        XCTAssertEqual(at_set_ascii_mode(req, 0), 0)
        XCTAssertEqual(at_transfer_window(req, offset, -1, Int64(totalSize)), 0)

        let code = localFile.path.withCString { localPtr in
            "".withCString { cmdPtr in
                at_perform(req, 2, localPtr, cmdPtr, nil, nil)
            }
        }
        XCTAssertEqual(code, 0, String(cString: at_error(req)))
        XCTAssertEqual(
            server.fileData(named: "resume.bin"),
            fullPayload,
            "Commands were: \(server.recordedCommands())"
        )
    }

    func testResumableUploadIssuesSingleListAndRejectsConflictUpfront() async throws {
        let server = LoopbackMockFTPServer()
        try server.start()
        defer { server.stop() }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aether-single-list-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload = Data("hello single list upload".utf8)
        let localFile = dir.appendingPathComponent("report.bin")
        try payload.write(to: localFile)

        let profile = ServerProfile(host: "127.0.0.1", port: server.port, username: "fixture", protocolKind: .ftp)
        let client = RemoteClient(profile: profile, credentials: Credentials(password: "fixture"))
        let store = ResumeTransferStore(directory: dir.appendingPathComponent("journal"))

        let task1 = try ResumableTransfer(
            direction: .upload,
            local: localFile,
            remote: "/report.bin",
            profile: profile,
            overwrite: false,
            store: store
        )
        try await task1.run(client: client)
        XCTAssertEqual(server.recordedListCount(), 1, "ResumableTransfer should list remote parent only once")
        XCTAssertEqual(server.fileData(named: "report.bin"), payload)

        let task2 = try ResumableTransfer(
            direction: .upload,
            local: localFile,
            remote: "/report.bin",
            profile: profile,
            overwrite: false,
            store: store
        )
        do {
            try await task2.run(client: client)
            XCTFail("Expected conflict error when overwrite is false")
        } catch TransferError.conflict(let name) {
            XCTAssertEqual(name, "report.bin")
        }
        XCTAssertEqual(server.recordedListCount(), 2, "Second ResumableTransfer should reject conflict after its own single LIST")
    }
}
