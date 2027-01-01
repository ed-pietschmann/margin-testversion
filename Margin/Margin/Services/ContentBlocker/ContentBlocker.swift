import CryptoKit
import Foundation
import Observation
import os
import WebKit

/// Something that hosts web content and wants to re-apply blocking when the rule lists change.
protocol ContentBlockingClient: AnyObject {
    func contentBlockerDidUpdate()
}

/// Turns all filter list sources into `WKContentRuleList`s and hands them to every tab.
///
/// Lists become active one by one: the bundled list is ready almost instantly, EasyList and
/// EasyPrivacy join as soon as they are loaded (from cache, or downloaded on first launch).
/// Compiled lists are cached by WebKit and only recompiled when their JSON changes.
@Observable
final class ContentBlocker {
    enum State: Equatable {
        case idle
        case compiling
        case ready
        case failed(String)
    }

    struct ListStatus: Identifiable, Equatable {
        enum Phase: Equatable {
            case loading
            case active(ruleCount: Int)
            case failed(String)
        }

        let id: String
        let name: String
        var phase: Phase
        var updatedAt: Date?
    }

    static let messageHandlerName = "marginBlocker"

    private(set) var state: State = .idle
    private(set) var lists: [ListStatus]
    private(set) var ruleLists: [WKContentRuleList] = []
    /// User script that reports resource URLs and hidden elements for the per-page counter.
    private(set) var counterScriptSource: String?
    private(set) var pausedHosts: Set<String>
    /// Matches reported URLs against the active rules; built off the main actor.
    @ObservationIgnored private(set) var matcher: BlockedRequestMatcher?

    var ruleCount: Int {
        lists.reduce(0) { total, list in
            if case .active(let count) = list.phase { return total + count }
            return total
        }
    }

    var isReady: Bool { state == .ready }

    @ObservationIgnored let sources: [any FilterListSource]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clients = NSHashTable<AnyObject>.weakObjects()
    @ObservationIgnored private var compiled: [String: [WKContentRuleList]] = [:]
    @ObservationIgnored private var rules: [String: [ContentBlockerRule]] = [:]
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var derivedStateGeneration = 0

    private static let pausedHostsKey = "ContentBlocker.pausedHosts"
    private static let hashKeyPrefix = "ContentBlocker.hash."
    private static let refreshCheckInterval: Duration = .seconds(6 * 60 * 60)

    init(
        sources: [any FilterListSource] = [
            BundledFilterListSource.marginBase,
            RemoteFilterListSource.easyList,
            RemoteFilterListSource.easyPrivacy,
        ],
        defaults: UserDefaults = .standard
    ) {
        self.sources = sources
        self.defaults = defaults
        self.pausedHosts = Set(defaults.stringArray(forKey: Self.pausedHostsKey) ?? [])
        self.lists = sources.map {
            ListStatus(id: $0.identifier, name: $0.displayName, phase: .loading, updatedAt: $0.lastUpdated)
        }
    }

    // MARK: Clients

    func register(_ client: ContentBlockingClient) {
        clients.add(client)
    }

    private func notifyClients() {
        for case let client as ContentBlockingClient in clients.allObjects {
            client.contentBlockerDidUpdate()
        }
    }

    // MARK: Loading

    /// Loads every source and keeps remote lists fresh. Safe to call repeatedly; only the
    /// first call does work.
    func prepare() async {
        guard state == .idle else { return }
        state = .compiling

        // Sources load concurrently; each activates as soon as it is compiled.
        let loads = sources.map { source in Task { await load(source) } }
        for load in loads { await load.value }
        if ruleLists.isEmpty {
            let errors = lists.compactMap { list -> String? in
                if case .failed(let message) = list.phase { return "\(list.name): \(message)" }
                return nil
            }
            state = .failed(errors.joined(separator: "\n"))
        }

        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshRemoteLists()
                try? await Task.sleep(for: Self.refreshCheckInterval)
            }
        }
    }

    private func load(_ source: any FilterListSource) async {
        do {
            let json = try await source.loadRuleJSON()
            try await activate(source, json: json)
        } catch {
            ContentBlockerLog.logger.error("\(source.identifier, privacy: .public): \(error.localizedDescription, privacy: .public)")
            setPhase(.failed(error.localizedDescription), for: source)
        }
    }

    /// Checks remote sources for updates and recompiles the ones that changed.
    func refreshRemoteLists() async {
        for source in sources {
            do {
                guard let json = try await source.refreshIfStale() else { continue }
                try await activate(source, json: json)
            } catch {
                // Keep the active rules; a failed refresh is retried on the next check.
                ContentBlockerLog.logger.error("Refresh \(source.identifier, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func activate(_ source: any FilterListSource, json: String) async throws {
        let decoded = try await Task.detached(priority: .utility) {
            try ContentBlockerRule.decodeList(json)
        }.value

        let chunks = try await Task.detached(priority: .utility) { () -> [String] in
            guard decoded.count > ContentBlockerRule.maxRulesPerList else { return [json] }
            return try stride(from: 0, to: decoded.count, by: ContentBlockerRule.maxRulesPerList).map {
                try ContentBlockerRule.encodeList(Array(decoded[$0..<min($0 + ContentBlockerRule.maxRulesPerList, decoded.count)]))
            }
        }.value

        let store = WKContentRuleListStore.default()!
        var compiledChunks: [WKContentRuleList] = []
        for (index, chunk) in chunks.enumerated() {
            let identifier = chunks.count == 1 ? source.identifier : "\(source.identifier).\(index)"
            if let list = try await ruleList(for: identifier, json: chunk, store: store) {
                compiledChunks.append(list)
            }
        }

        compiled[source.identifier] = compiledChunks
        rules[source.identifier] = decoded
        if let index = lists.firstIndex(where: { $0.id == source.identifier }) {
            lists[index].phase = .active(ruleCount: decoded.count)
            lists[index].updatedAt = source.lastUpdated
        }
        await rebuildDerivedState()
    }

    private func setPhase(_ phase: ListStatus.Phase, for source: any FilterListSource) {
        if let index = lists.firstIndex(where: { $0.id == source.identifier }) {
            lists[index].phase = phase
        }
    }

    /// Recomputes what tabs consume, in source order, and tells them.
    private func rebuildDerivedState() async {
        derivedStateGeneration += 1
        let generation = derivedStateGeneration
        let orderedRules = sources.flatMap { rules[$0.identifier] ?? [] }
        let handlerName = Self.messageHandlerName

        let (script, matcher) = await Task.detached(priority: .utility) {
            (
                BlockedCounterScript.source(for: orderedRules, messageHandler: handlerName),
                BlockedRequestMatcher(rules: orderedRules)
            )
        }.value
        // A newer rebuild started while this one ran; let it win.
        guard generation == derivedStateGeneration else { return }

        ruleLists = sources.flatMap { compiled[$0.identifier] ?? [] }
        counterScriptSource = script
        self.matcher = matcher
        state = ruleLists.isEmpty ? state : .ready
        notifyClients()
    }

    private func ruleList(
        for identifier: String,
        json: String,
        store: WKContentRuleListStore
    ) async throws -> WKContentRuleList? {
        let hash = SHA256.hash(data: Data(json.utf8)).map { String(format: "%02x", $0) }.joined()
        let hashKey = Self.hashKeyPrefix + identifier

        if defaults.string(forKey: hashKey) == hash,
           let cached = try? await store.contentRuleList(forIdentifier: identifier) {
            return cached
        }
        let start = Date()
        let list = try await store.compileContentRuleList(
            forIdentifier: identifier,
            encodedContentRuleList: json
        )
        defaults.set(hash, forKey: hashKey)
        let seconds = Date().timeIntervalSince(start)
        ContentBlockerLog.logger.info("Compiled \(identifier, privacy: .public) in \(seconds, format: .fixed(precision: 2))s")
        return list
    }

    // MARK: Pausing

    static func normalizedHost(_ host: String?) -> String? {
        guard var host = host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    func isPaused(host: String?) -> Bool {
        guard let host = Self.normalizedHost(host) else { return false }
        return pausedHosts.contains(host)
    }

    /// Persists the pause state for a host. Only for standard tabs; Tor tabs keep it in memory.
    func setPaused(_ paused: Bool, host: String?) {
        guard let host = Self.normalizedHost(host) else { return }
        if paused { pausedHosts.insert(host) } else { pausedHosts.remove(host) }
        defaults.set(Array(pausedHosts).sorted(), forKey: Self.pausedHostsKey)
    }
}
