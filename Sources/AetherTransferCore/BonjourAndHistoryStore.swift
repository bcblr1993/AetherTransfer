import Foundation
import Network
import Darwin

public struct DiscoveredLocalServer: Identifiable, Hashable, Sendable {
    public var id: String
    public let name: String
    public let host: String
    public let port: Int
    public let protocolKind: TransferProtocol
    public let serviceType: String

    public init(
        id: String? = nil,
        name: String,
        host: String,
        port: Int,
        protocolKind: TransferProtocol,
        serviceType: String
    ) {
        self.id = id ?? "\(serviceType)::\(name)"
        self.name = name
        self.host = host
        self.port = port
        self.protocolKind = protocolKind
        self.serviceType = serviceType
    }
}

public final class BonjourServerDiscovery: @unchecked Sendable {
    private static let serviceMappings: [(type: String, protocolKind: TransferProtocol)] = [
        ("_sftp-ssh._tcp", .sftp),
        ("_ftp._tcp", .ftp),
        ("_webdav._tcp", .webdav)
    ]

    private let queue = DispatchQueue(label: "com.aethernative.AetherTransfer.bonjour", qos: .utility)
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var browsers: [NWBrowser] = []
    private var pendingConnections: [String: NWConnection] = [:]
    private var pendingTimeouts: [String: DispatchWorkItem] = [:]
    private var discoveredByKey: [String: DiscoveredLocalServer] = [:]
    private var lastEmitted: [DiscoveredLocalServer] = []
    private var onChangeHandler: (@Sendable ([DiscoveredLocalServer]) -> Void)?

    public init() {}

    deinit {
        stop()
    }

    public func start(onChange: @escaping @Sendable ([DiscoveredLocalServer]) -> Void) {
        let currentGeneration = resetState(newOnChange: onChange)
        queue.async { [weak self] in
            self?.startBrowsers(for: currentGeneration)
        }
    }

    public func stop() {
        _ = resetState(newOnChange: nil)
    }

    @discardableResult
    private func resetState(newOnChange: (@Sendable ([DiscoveredLocalServer]) -> Void)?) -> UInt64 {
        let activeBrowsers: [NWBrowser]
        let activeConnections: [NWConnection]
        let activeTimeouts: [DispatchWorkItem]
        let currentGeneration: UInt64

        lock.lock()
        generation &+= 1
        currentGeneration = generation
        activeBrowsers = browsers
        activeConnections = Array(pendingConnections.values)
        activeTimeouts = Array(pendingTimeouts.values)
        browsers.removeAll()
        pendingConnections.removeAll()
        pendingTimeouts.removeAll()
        discoveredByKey.removeAll()
        lastEmitted.removeAll()
        onChangeHandler = newOnChange
        lock.unlock()

        for workItem in activeTimeouts {
            workItem.cancel()
        }
        for connection in activeConnections {
            connection.cancel()
        }
        for browser in activeBrowsers {
            browser.cancel()
        }
        return currentGeneration
    }

    private func startBrowsers(for expectedGeneration: UInt64) {
        guard isCurrentGeneration(expectedGeneration) else { return }

        var createdBrowsers: [NWBrowser] = []
        for mapping in Self.serviceMappings {
            let parameters = NWParameters.tcp
            let descriptor = NWBrowser.Descriptor.bonjour(type: mapping.type, domain: "local.")
            let browser = NWBrowser(for: descriptor, using: parameters)

            browser.stateUpdateHandler = { [weak self, weak browser] state in
                guard let self else { return }
                if case .failed = state {
                    if let browser {
                        self.removeBrowser(browser, expectedGeneration: expectedGeneration)
                        browser.cancel()
                    }
                }
            }

            browser.browseResultsChangedHandler = { [weak self] results, _ in
                self?.handleResults(
                    results,
                    serviceType: mapping.type,
                    protocolKind: mapping.protocolKind,
                    expectedGeneration: expectedGeneration
                )
            }

            createdBrowsers.append(browser)
        }

        lock.lock()
        guard generation == expectedGeneration else {
            lock.unlock()
            for browser in createdBrowsers {
                browser.cancel()
            }
            return
        }
        browsers = createdBrowsers
        lock.unlock()

        for browser in createdBrowsers {
            browser.start(queue: queue)
        }
    }

    private func isCurrentGeneration(_ expectedGeneration: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == expectedGeneration && onChangeHandler != nil
    }

    private func removeBrowser(_ browser: NWBrowser, expectedGeneration: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard generation == expectedGeneration else { return }
        browsers.removeAll { $0 === browser }
    }

    private func handleResults(
        _ results: Set<NWBrowser.Result>,
        serviceType: String,
        protocolKind: TransferProtocol,
        expectedGeneration: UInt64
    ) {
        guard isCurrentGeneration(expectedGeneration) else { return }

        var activeKeys: Set<String> = []
        var endpointsToResolve: [(key: String, name: String, endpoint: NWEndpoint)] = []

        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            let key = "\(serviceType)::\(name)"
            activeKeys.insert(key)
            endpointsToResolve.append((key: key, name: name, endpoint: result.endpoint))
        }

        let removedKeys: [String]
        let cancelledConnections: [NWConnection]
        let cancelledTimeouts: [DispatchWorkItem]
        var pendingToStart: [(key: String, name: String, endpoint: NWEndpoint)] = []

        lock.lock()
        guard generation == expectedGeneration else {
            lock.unlock()
            return
        }

        let servicePrefix = "\(serviceType)::"
        removedKeys = Set(discoveredByKey.keys).union(pendingConnections.keys).filter {
            $0.hasPrefix(servicePrefix) && !activeKeys.contains($0)
        }

        var connectionsToCancel: [NWConnection] = []
        var timeoutsToCancel: [DispatchWorkItem] = []
        for key in removedKeys {
            discoveredByKey.removeValue(forKey: key)
            if let conn = pendingConnections.removeValue(forKey: key) {
                connectionsToCancel.append(conn)
            }
            if let item = pendingTimeouts.removeValue(forKey: key) {
                timeoutsToCancel.append(item)
            }
        }
        cancelledConnections = connectionsToCancel
        cancelledTimeouts = timeoutsToCancel

        for item in endpointsToResolve {
            if discoveredByKey[item.key] == nil && pendingConnections[item.key] == nil {
                pendingToStart.append(item)
            }
        }
        lock.unlock()

        for item in cancelledTimeouts { item.cancel() }
        for conn in cancelledConnections { conn.cancel() }

        if !removedKeys.isEmpty {
            emitChangesIfNeeded(expectedGeneration: expectedGeneration)
        }

        for item in pendingToStart {
            resolveEndpoint(
                item.endpoint,
                key: item.key,
                name: item.name,
                serviceType: serviceType,
                protocolKind: protocolKind,
                expectedGeneration: expectedGeneration
            )
        }
    }

    private func resolveEndpoint(
        _ endpoint: NWEndpoint,
        key: String,
        name: String,
        serviceType: String,
        protocolKind: TransferProtocol,
        expectedGeneration: UInt64
    ) {
        let connection = NWConnection(to: endpoint, using: .tcp)
        let timeoutItem = DispatchWorkItem { [weak self] in
            self?.cancelPendingResolution(key: key, expectedGeneration: expectedGeneration)
        }

        lock.lock()
        guard generation == expectedGeneration,
              onChangeHandler != nil,
              pendingConnections[key] == nil else {
            lock.unlock()
            return
        }
        pendingConnections[key] = connection
        pendingTimeouts[key] = timeoutItem
        lock.unlock()

        let checkResolved: @Sendable () -> Void = { [weak self, weak connection] in
            guard let self, let connection else { return }
            self.inspectResolvedPath(
                from: connection,
                key: key,
                name: name,
                serviceType: serviceType,
                protocolKind: protocolKind,
                expectedGeneration: expectedGeneration
            )
        }

        connection.pathUpdateHandler = { _ in
            checkResolved()
        }

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            checkResolved()
            switch state {
            case .failed, .cancelled:
                self.cancelPendingResolution(key: key, expectedGeneration: expectedGeneration)
            default:
                break
            }
        }

        queue.asyncAfter(deadline: .now() + 2.5, execute: timeoutItem)
        connection.start(queue: queue)
    }

    private func inspectResolvedPath(
        from connection: NWConnection,
        key: String,
        name: String,
        serviceType: String,
        protocolKind: TransferProtocol,
        expectedGeneration: UInt64
    ) {
        guard let remoteEndpoint = connection.currentPath?.remoteEndpoint,
              case let .hostPort(nwHost, nwPort) = remoteEndpoint else {
            return
        }

        let host = Self.hostString(from: nwHost)
        let port = Int(nwPort.rawValue)
        guard !host.isEmpty, port > 0 else { return }

        let server = DiscoveredLocalServer(
            id: key,
            name: name,
            host: host,
            port: port,
            protocolKind: protocolKind,
            serviceType: serviceType
        )

        let timeoutToCancel: DispatchWorkItem?
        let connectionToCancel: NWConnection?

        lock.lock()
        guard generation == expectedGeneration else {
            lock.unlock()
            return
        }
        discoveredByKey[key] = server
        connectionToCancel = pendingConnections.removeValue(forKey: key)
        timeoutToCancel = pendingTimeouts.removeValue(forKey: key)
        lock.unlock()

        timeoutToCancel?.cancel()
        connectionToCancel?.cancel()

        emitChangesIfNeeded(expectedGeneration: expectedGeneration)
    }

    private func cancelPendingResolution(key: String, expectedGeneration: UInt64) {
        let connectionToCancel: NWConnection?
        let timeoutToCancel: DispatchWorkItem?

        lock.lock()
        guard generation == expectedGeneration else {
            lock.unlock()
            return
        }
        connectionToCancel = pendingConnections.removeValue(forKey: key)
        timeoutToCancel = pendingTimeouts.removeValue(forKey: key)
        lock.unlock()

        timeoutToCancel?.cancel()
        connectionToCancel?.cancel()
    }

    private func emitChangesIfNeeded(expectedGeneration: UInt64) {
        let handler: (@Sendable ([DiscoveredLocalServer]) -> Void)?
        let sortedServers: [DiscoveredLocalServer]

        lock.lock()
        guard generation == expectedGeneration, let currentHandler = onChangeHandler else {
            lock.unlock()
            return
        }
        let candidate = discoveredByKey.values.sorted { lhs, rhs in
            let nameOrder = lhs.name.localizedStandardCompare(rhs.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            if lhs.protocolKind.rawValue != rhs.protocolKind.rawValue {
                return lhs.protocolKind.rawValue < rhs.protocolKind.rawValue
            }
            if lhs.host != rhs.host { return lhs.host < rhs.host }
            return lhs.port < rhs.port
        }
        guard candidate != lastEmitted else {
            lock.unlock()
            return
        }
        lastEmitted = candidate
        sortedServers = candidate
        handler = currentHandler
        lock.unlock()

        handler?(sortedServers)
    }

    private static func hostString(from host: NWEndpoint.Host) -> String {
        switch host {
        case .name(let hostname, _):
            return hostname.hasSuffix(".") ? String(hostname.dropLast()) : hostname
        case .ipv4(let address):
            return "\(address)"
        case .ipv6(let address):
            let raw = "\(address)"
            if let percent = raw.firstIndex(of: "%") {
                return String(raw[..<percent])
            }
            return raw
        @unknown default:
            return "\(host)"
        }
    }
}

public struct ConnectionHistoryEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var profileId: UUID?
    public var name: String
    public var host: String
    public var port: Int
    public var username: String
    public var protocolKind: TransferProtocol
    public var remotePath: String
    public var connectedAt: Date
    public var colorTag: String?

    public init(
        id: UUID = UUID(),
        profileId: UUID? = nil,
        name: String,
        host: String,
        port: Int,
        username: String,
        protocolKind: TransferProtocol,
        remotePath: String = "/",
        connectedAt: Date = Date(),
        colorTag: String? = nil
    ) {
        self.id = id
        self.profileId = profileId
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.protocolKind = protocolKind
        self.remotePath = remotePath
        self.connectedAt = connectedAt
        self.colorTag = colorTag
    }
}

private enum HistoryStoreCoordinator {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var pathLocks: [String: NSLock] = [:]

    static func withFileLock<T>(for url: URL, _ body: () throws -> T) rethrows -> T {
        let key = url.standardizedFileURL.path
        lock.lock()
        let fileLock: NSLock
        if let existing = pathLocks[key] {
            fileLock = existing
        } else {
            fileLock = NSLock()
            pathLocks[key] = fileLock
        }
        lock.unlock()

        fileLock.lock()
        defer { fileLock.unlock() }
        return try body()
    }
}

public struct ConnectionHistoryStore: Sendable {
    private static let maxEntries = 100
    private static let maxFileBytes = 4 * 1024 * 1024

    public let fileURL: URL

    public init(directory: URL? = nil) {
        let baseDirectory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AetherTransfer", isDirectory: true)
        self.fileURL = baseDirectory.appendingPathComponent("history.json", isDirectory: false)
    }

    public func load() async -> [ConnectionHistoryEntry] {
        (try? await ResumeIO.run {
            HistoryStoreCoordinator.withFileLock(for: fileURL) {
                Self.loadSync(from: fileURL)
            }
        }) ?? []
    }

    public func record(_ entry: ConnectionHistoryEntry) async throws {
        try await ResumeIO.run {
            try HistoryStoreCoordinator.withFileLock(for: fileURL) {
                var entries = Self.loadSync(from: fileURL)
                let normalizedHost = entry.host.lowercased()
                entries.removeAll { existing in
                    existing.protocolKind == entry.protocolKind &&
                    existing.host.lowercased() == normalizedHost &&
                    existing.port == entry.port &&
                    existing.username == entry.username
                }
                entries.insert(entry, at: 0)
                entries.sort { $0.connectedAt > $1.connectedAt }
                if entries.count > Self.maxEntries {
                    entries = Array(entries.prefix(Self.maxEntries))
                }
                try Self.saveSync(entries, to: fileURL)
            }
        }
    }

    public func clear() async throws {
        try await ResumeIO.run {
            try HistoryStoreCoordinator.withFileLock(for: fileURL) {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.removeItem(at: fileURL)
                }
            }
        }
    }

    public func remove(id: UUID) async throws {
        try await ResumeIO.run {
            try HistoryStoreCoordinator.withFileLock(for: fileURL) {
                guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
                var entries = Self.loadSync(from: fileURL)
                let originalCount = entries.count
                entries.removeAll { $0.id == id }
                guard entries.count != originalCount else { return }
                try Self.saveSync(entries, to: fileURL)
            }
        }
    }

    public static func relativeDateLabel(for date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            return L10n.tr("今天", "Today")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return L10n.tr("昨天", "Yesterday")
        }
        return date.formatted(date: .numeric, time: .omitted)
    }

    private static func loadSync(from fileURL: URL) -> [ConnectionHistoryEntry] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let descriptor = Darwin.open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return [] }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0,
              metadata.st_mode & S_IFMT == S_IFREG,
              metadata.st_size <= maxFileBytes else {
            return []
        }

        guard let data = try? handle.read(upToCount: maxFileBytes + 1),
              data.count <= maxFileBytes,
              !data.isEmpty else {
            return []
        }

        return (try? JSONDecoder().decode([ConnectionHistoryEntry].self, from: data)) ?? []
    }

    private static func saveSync(_ entries: [ConnectionHistoryEntry], to fileURL: URL) throws {
        try ResumeIO.makePrivateDirectory(fileURL.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(entries)
        try ResumeIO.writePrivate(data, to: fileURL)
    }
}
