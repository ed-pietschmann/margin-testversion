import AppKit
import Darwin
import Foundation
import Observation
import os

/// Runs Margin's Tor helper and exposes its SOCKS5 proxy.
///
/// The `margin-tor` helper ships inside the app bundle (built by `Tools/build-margin-tor.sh`
/// from `Tools/margin-tor`). It embeds Arti, the Rust Tor client, runs in Margin's sandbox
/// (child processes inherit it), keeps its directory cache and guard state in Margin's
/// container and listens on a localhost port it picks itself. Until it reports `ready`, Tor
/// tabs cannot be opened (fail closed).
///
/// The helper's stdin is a lifeline: it exits as soon as Margin's end closes, which also
/// covers crashes, so it never outlives Margin. Its stdout carries JSON events: bootstrap
/// progress, the exit countries of the current consensus and the route of each tab.
@Observable
final class ArtiTorService: TorService {
    private(set) var status: TorStatus
    private(set) var exitCountries: [String: Int] = [:]
    private var routes: [String: TorRoute] = [:]
    private var connectionErrors: [String: String] = [:]

    @ObservationIgnored private var process: Process?
    /// Margin's end of the helper's stdin. Closing it stops the helper.
    @ObservationIgnored private var lifeline: FileHandle?
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Error>] = []
    @ObservationIgnored private var recentOutput: [String] = []
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?
    /// Part of every SOCKS username; changing it puts new tabs on new circuits.
    @ObservationIgnored private var identityEpoch = UUID().uuidString

    /// Bootstrapping a fresh client takes a few seconds, a blocked network much longer.
    private static let bootstrapTimeout: Duration = .seconds(120)
    private static let log = Logger(subsystem: "com.pilcr.Margin", category: "Tor")

    static var executableURL: URL? {
        Bundle.main.url(forResource: "margin-tor", withExtension: nil)
    }

    init() {
        status = Self.executableURL == nil ? .unavailable : .stopped
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.terminateProcess() }
        }
    }

    // MARK: TorService

    func start() async throws {
        switch status {
        case .ready:
            return
        case .starting:
            return try await waitUntilReady()
        case .unavailable:
            throw TorServiceError.notIntegrated
        case .stopped, .failed:
            break
        }
        guard let executable = Self.executableURL else { throw TorServiceError.notIntegrated }

        status = .starting(progress: 0)
        isStopping = false
        recentOutput = []
        do {
            try launch(executable)
        } catch {
            status = .failed(error.localizedDescription)
            throw error
        }
        try await waitUntilReady()
    }

    func stop() async {
        isStopping = true
        terminateProcess()
        status = Self.executableURL == nil ? .unavailable : .stopped
        finishWaiters(with: TorServiceError.stopped)
    }

    func requestNewIdentity() async throws {
        // Existing tabs keep their circuits; tabs opened from now on get fresh ones.
        identityEpoch = UUID().uuidString
    }

    func endpointForNewTab(exitCountry: String?) -> TorProxyEndpoint? {
        guard case .ready(let port) = status else { return nil }
        return TorProxyEndpoint(
            port: port,
            isolationKey: "margin-\(identityEpoch)-\(UUID().uuidString)",
            exitCountry: exitCountry
        )
    }

    func route(for isolationKey: String) -> TorRoute? {
        routes[isolationKey]
    }

    func connectionError(for isolationKey: String) -> String? {
        connectionErrors[isolationKey]
    }

    // MARK: Process

    private func launch(_ executable: URL) throws {
        let directories = try Self.prepareDirectories()

        let process = Process()
        process.executableURL = executable
        process.arguments = ["--state", directories.state.path, "--cache", directories.cache.path]
        process.currentDirectoryURL = directories.root
        let lifeline = Pipe()
        process.standardInput = lifeline

        let output = Pipe()
        process.standardOutput = output
        // Arti's own log lines go to stderr; keep the last ones for error messages.
        let errors = Pipe()
        process.standardError = errors

        let service = WeakReference(self)
        let events = LineSplitter { line in
            Task { @MainActor in service.value?.handleEvent(line) }
        }
        let logLines = LineSplitter { line in
            Task { @MainActor in service.value?.handleLog(line) }
        }
        output.fileHandleForReading.readabilityHandler = Self.reader(feeding: events)
        errors.fileHandleForReading.readabilityHandler = Self.reader(feeding: logLines)
        process.terminationHandler = { finished in
            let code = finished.terminationStatus
            Task { @MainActor in service.value?.handleExit(of: finished, code: code) }
        }

        do {
            try process.run()
        } catch {
            throw TorServiceError.launchFailed(error.localizedDescription)
        }
        self.process = process
        self.lifeline = lifeline.fileHandleForWriting
        Self.log.info("Tor helper started, pid \(process.processIdentifier)")

        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.bootstrapTimeout)
            guard !Task.isCancelled, let self, case .starting = self.status else { return }
            self.fail(with: TorServiceError.timedOut)
        }
    }

    private nonisolated static func reader(feeding lines: LineSplitter) -> @Sendable (FileHandle) -> Void {
        { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                lines.append(data)
            }
        }
    }

    private func handleLog(_ line: String) {
        Self.log.debug("tor: \(line, privacy: .public)")
        recentOutput.append(line)
        if recentOutput.count > 30 { recentOutput.removeFirst(recentOutput.count - 30) }
    }

    private func handleEvent(_ line: String) {
        guard let data = line.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = event["event"] as? String else {
            handleLog(line)
            return
        }
        switch name {
        case "progress":
            if case .starting = status, let percent = event["percent"] as? Double {
                status = .starting(progress: min(max(percent / 100, 0), 1))
            }
        case "ready":
            guard case .starting = status, let port = (event["port"] as? NSNumber)?.uint16Value else { return }
            timeoutTask?.cancel()
            status = .ready(socksPort: port)
            finishWaiters(with: nil)
        case "countries":
            if let exits = event["exits"] as? [String: NSNumber] {
                exitCountries = exits.mapValues(\.intValue)
            }
        case "route":
            guard let key = event["key"] as? String, let hops = event["hops"] as? [[String: Any]] else { return }
            routes[key] = TorRoute(
                countries: hops.filter { $0["virtual"] == nil }.map { $0["cc"] as? String },
                reachesOnionService: hops.contains { $0["virtual"] != nil }
            )
            connectionErrors[key] = nil
        case "stream_error":
            guard let key = event["key"] as? String else { return }
            connectionErrors[key] = event["message"] as? String ?? ""
        case "fatal":
            let message = event["message"] as? String ?? ""
            Self.log.error("Tor helper failed: \(message, privacy: .public)")
            recentOutput.append(message)
        default:
            break
        }
    }

    private func handleExit(of finished: Process, code: Int32) {
        guard finished === process else { return }
        process = nil
        try? lifeline?.close()
        lifeline = nil
        timeoutTask?.cancel()
        routes = [:]
        connectionErrors = [:]
        if isStopping { return }
        let reason = recentOutput.last.map(Self.shortened) ?? String(localized: "Code \(code)")
        Self.log.error("Tor helper exited with code \(code): \(reason, privacy: .public)")
        status = .failed(reason)
        finishWaiters(with: TorServiceError.exited(reason))
    }

    private func fail(with error: TorServiceError) {
        isStopping = true
        terminateProcess()
        status = .failed(error.localizedDescription)
        finishWaiters(with: error)
    }

    /// Closing the lifeline makes the helper exit.
    private func terminateProcess() {
        try? lifeline?.close()
        lifeline = nil
    }

    private func waitUntilReady() async throws {
        try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func finishWaiters(with error: Error?) {
        let pending = waiters
        waiters = []
        for waiter in pending {
            if let error { waiter.resume(throwing: error) } else { waiter.resume() }
        }
    }

    // MARK: Files

    private struct Directories {
        let root: URL
        let cache: URL
        let state: URL
    }

    private static func prepareDirectories() throws -> Directories {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let root = support.appending(path: "Margin/Tor", directoryHint: .isDirectory)
        let directories = Directories(
            root: root,
            cache: root.appending(path: "cache", directoryHint: .isDirectory),
            state: root.appending(path: "state", directoryHint: .isDirectory)
        )
        // Arti refuses directories that other users can write to.
        for url in [root, directories.cache, directories.state] {
            try FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        // Left over from the earlier arti binary; the helper needs no config file.
        try? FileManager.default.removeItem(at: root.appending(path: "arti.toml"))
        return directories
    }

    private static func shortened(_ line: String) -> String {
        // Drop Arti's timestamp and level prefix for display.
        let parts = line.split(separator: ":", maxSplits: 3)
        let text = parts.count == 4 && line.contains("Z ") ? String(parts[3]) : line
        return String(text.trimmingCharacters(in: .whitespaces).prefix(160))
    }
}

/// Hands a weak reference to callbacks that run on other threads; only read on the main actor.
private nonisolated final class WeakReference<Value: AnyObject>: @unchecked Sendable {
    weak var value: Value?
    init(_ value: Value) { self.value = value }
}

/// Collects pipe output and calls `onLine` for each complete line. Called from the pipe's
/// background queue.
private nonisolated final class LineSplitter: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let onLine: @Sendable (String) -> Void

    init(onLine: @escaping @Sendable (String) -> Void) {
        self.onLine = onLine
    }

    func append(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let line = String(data: lineData, encoding: .utf8), !line.isEmpty {
                lines.append(line)
            }
        }
        lock.unlock()
        lines.forEach(onLine)
    }
}
