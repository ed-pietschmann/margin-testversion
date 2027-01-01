import Foundation
import os

/// A source of content blocking rules. Each source is compiled into its own
/// `WKContentRuleList`, so sources can be updated and cached independently.
protocol FilterListSource {
    /// Stable identifier; used as the `WKContentRuleList` identifier and cache key.
    var identifier: String { get }
    var displayName: String { get }
    /// When the rules were last fetched from their origin, if they have one.
    var lastUpdated: Date? { get }
    /// Returns the rules in Safari content blocker JSON format, from cache when possible.
    func loadRuleJSON() async throws -> String
    /// Fetches a newer version if the cached one is stale. Returns the new JSON, or nil
    /// when nothing changed.
    func refreshIfStale() async throws -> String?
}

extension FilterListSource {
    var lastUpdated: Date? { nil }
    func refreshIfStale() async throws -> String? { nil }
}

enum FilterListError: LocalizedError {
    case missingResource(String)
    case badResponse(URL, Int)
    case notText(URL)

    var errorDescription: String? {
        switch self {
        case .missingResource(let name): "Regel-Set \(name) fehlt im App-Bundle."
        case .badResponse(let url, let status): "\(url.host ?? url.absoluteString) antwortet mit \(status)."
        case .notText(let url): "\(url.host ?? url.absoluteString) liefert keine Filterliste."
        }
    }
}

// MARK: - Bundled

/// Rules shipped inside the app bundle. Always available, also offline and on first launch.
struct BundledFilterListSource: FilterListSource {
    let identifier: String
    let displayName: String
    let resourceName: String

    static let marginBase = BundledFilterListSource(
        identifier: "margin.base.v2",
        displayName: "Margin Basis",
        resourceName: "margin-base-rules"
    )

    func loadRuleJSON() async throws -> String {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "json") else {
            throw FilterListError.missingResource(resourceName)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}

// MARK: - Remote (EasyList, EasyPrivacy)

/// A filter list in Adblock Plus syntax, downloaded and converted on device.
///
/// The raw list and the converted JSON are cached in Application Support, so launches work
/// offline and need no network. Refreshes use conditional requests (ETag / Last-Modified).
/// When the converter version changes, the cached raw list is reconverted without a download.
struct RemoteFilterListSource: FilterListSource {
    let identifier: String
    let displayName: String
    let url: URL
    var refreshInterval: TimeInterval = 60 * 60 * 24 * 2
    var converter: any AdblockFilterConverter = AdblockPlusConverter()

    static let easyList = RemoteFilterListSource(
        identifier: "easylist",
        displayName: "EasyList",
        url: URL(string: "https://easylist.to/easylist/easylist.txt")!
    )

    static let easyPrivacy = RemoteFilterListSource(
        identifier: "easyprivacy",
        displayName: "EasyPrivacy",
        url: URL(string: "https://easylist.to/easylist/easyprivacy.txt")!
    )

    private var cache: FilterListCache { FilterListCache(identifier: identifier) }

    var lastUpdated: Date? { cache.metadata()?.fetchedAt }

    func loadRuleJSON() async throws -> String {
        let cache = cache
        let converter = converter
        // Cache reads and reconversion are file IO and CPU work: keep them off the main actor.
        let cached = await Task.detached(priority: .utility) { () -> String? in
            if let metadata = cache.metadata(), metadata.converterVersion == converter.version,
               let json = cache.convertedJSON() {
                return json
            }
            if let raw = cache.rawText(), var metadata = cache.metadata() {
                let json = try? Self.convert(raw, with: converter, identifier: cache.identifier, metadata: &metadata)
                if let json { try? cache.store(raw: nil, json: json, metadata: metadata) }
                return json
            }
            return nil
        }.value

        if let cached { return cached }
        guard let downloaded = try await download(conditional: false) else {
            throw FilterListError.notText(url)
        }
        return downloaded
    }

    func refreshIfStale() async throws -> String? {
        if let fetchedAt = cache.metadata()?.fetchedAt,
           Date().timeIntervalSince(fetchedAt) < refreshInterval {
            return nil
        }
        return try await download(conditional: true)
    }

    // MARK: Download

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private func download(conditional: Bool) async throws -> String? {
        let cache = cache
        var request = URLRequest(url: url)
        if conditional, let metadata = cache.metadata() {
            if let etag = metadata.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            if let lastModified = metadata.lastModified {
                request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
            }
        }

        let (data, response) = try await Self.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 304, var metadata = cache.metadata() {
            metadata.fetchedAt = Date()
            try? cache.storeMetadata(metadata)
            ContentBlockerLog.logger.info("\(identifier, privacy: .public): unchanged (304)")
            return nil
        }
        guard status == 200 else { throw FilterListError.badResponse(url, status) }

        let raw = String(decoding: data, as: UTF8.self)
        // A real ABP list starts with its header; anything else (captive portal, error page)
        // must not replace a working cache.
        guard raw.hasPrefix("[Adblock") || raw.hasPrefix("!") else { throw FilterListError.notText(url) }

        let http = response as? HTTPURLResponse
        let converter = converter
        let identifier = identifier
        return try await Task.detached(priority: .utility) {
            var metadata = FilterListCache.Metadata(
                etag: http?.value(forHTTPHeaderField: "ETag"),
                lastModified: http?.value(forHTTPHeaderField: "Last-Modified"),
                fetchedAt: Date(),
                converterVersion: converter.version,
                ruleCount: 0,
                skippedCount: 0
            )
            let json = try Self.convert(raw, with: converter, identifier: identifier, metadata: &metadata)
            try cache.store(raw: raw, json: json, metadata: metadata)
            return json
        }.value
    }

    nonisolated private static func convert(
        _ raw: String,
        with converter: any AdblockFilterConverter,
        identifier: String,
        metadata: inout FilterListCache.Metadata
    ) throws -> String {
        let start = Date()
        let result = converter.convert(raw)
        metadata.converterVersion = converter.version
        metadata.ruleCount = result.rules.count
        metadata.skippedCount = result.skippedCount
        let seconds = Date().timeIntervalSince(start)
        ContentBlockerLog.logger.info(
            "\(identifier, privacy: .public): \(result.filterCount) filters → \(result.rules.count) rules, \(result.skippedCount) skipped, \(seconds, format: .fixed(precision: 2))s"
        )
        return try ContentBlockerRule.encodeList(result.rules)
    }
}

// MARK: - Disk cache

/// Files in Application Support/Margin/FilterLists: `<id>.txt` (raw), `<id>.json`
/// (converted), `<id>.meta.json`.
nonisolated struct FilterListCache: Sendable {
    nonisolated struct Metadata: Codable, Sendable {
        var etag: String?
        var lastModified: String?
        var fetchedAt: Date
        var converterVersion: Int
        var ruleCount: Int
        var skippedCount: Int
    }

    let identifier: String

    private var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Margin/FilterLists", isDirectory: true)
    }

    private var rawURL: URL { directory.appendingPathComponent("\(identifier).txt") }
    private var jsonURL: URL { directory.appendingPathComponent("\(identifier).json") }
    private var metadataURL: URL { directory.appendingPathComponent("\(identifier).meta.json") }

    func metadata() -> Metadata? {
        guard let data = try? Data(contentsOf: metadataURL) else { return nil }
        return try? JSONDecoder().decode(Metadata.self, from: data)
    }

    func convertedJSON() -> String? {
        try? String(contentsOf: jsonURL, encoding: .utf8)
    }

    func rawText() -> String? {
        try? String(contentsOf: rawURL, encoding: .utf8)
    }

    /// Writes the files; metadata last, so a crash never leaves metadata pointing at
    /// missing data.
    func store(raw: String?, json: String, metadata: Metadata) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let raw { try raw.write(to: rawURL, atomically: true, encoding: .utf8) }
        try json.write(to: jsonURL, atomically: true, encoding: .utf8)
        try storeMetadata(metadata)
    }

    func storeMetadata(_ metadata: Metadata) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(metadata).write(to: metadataURL, options: .atomic)
    }
}

nonisolated enum ContentBlockerLog {
    static let logger = Logger(subsystem: "com.pilcr.Margin", category: "ContentBlocker")
}
