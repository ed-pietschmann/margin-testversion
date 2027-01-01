import Foundation

/// One rule in Safari's content blocker JSON format.
/// Used to read bundled lists and as the output type of `AdblockPlusConverter`.
/// Format reference: https://developer.apple.com/documentation/safariservices/creating-a-content-blocker
nonisolated struct ContentBlockerRule: Codable, Hashable, Sendable {
    nonisolated struct Trigger: Codable, Hashable, Sendable {
        var urlFilter: String
        var urlFilterIsCaseSensitive: Bool?
        var resourceType: [String]?
        var loadType: [String]?
        var loadContext: [String]?
        var ifDomain: [String]?
        var unlessDomain: [String]?

        init(
            urlFilter: String,
            urlFilterIsCaseSensitive: Bool? = nil,
            resourceType: [String]? = nil,
            loadType: [String]? = nil,
            loadContext: [String]? = nil,
            ifDomain: [String]? = nil,
            unlessDomain: [String]? = nil
        ) {
            self.urlFilter = urlFilter
            self.urlFilterIsCaseSensitive = urlFilterIsCaseSensitive
            self.resourceType = resourceType
            self.loadType = loadType
            self.loadContext = loadContext
            self.ifDomain = ifDomain
            self.unlessDomain = unlessDomain
        }

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case urlFilterIsCaseSensitive = "url-filter-is-case-sensitive"
            case resourceType = "resource-type"
            case loadType = "load-type"
            case loadContext = "load-context"
            case ifDomain = "if-domain"
            case unlessDomain = "unless-domain"
        }
    }

    nonisolated struct Action: Codable, Hashable, Sendable {
        nonisolated enum Kind: String, Codable, Sendable {
            case block
            case blockCookies = "block-cookies"
            case cssDisplayNone = "css-display-none"
            case ignorePreviousRules = "ignore-previous-rules"
            case makeHTTPS = "make-https"
        }

        var type: Kind
        var selector: String?
    }

    var trigger: Trigger
    var action: Action
}

nonisolated extension ContentBlockerRule {
    /// WebKit rejects a single compiled list above this many rules.
    static let maxRulesPerList = 150_000

    /// Matches any scheme and optional subdomains before a host, the equivalent of ABP's `||`.
    static let hostAnchorPrefix = #"^[^:]+://+([^/]+\.)?"#
    /// Equivalent of ABP's `^` separator. WebKit regexes have no alternation, so the
    /// "end of URL" case of `^` cannot be expressed; hosts are always followed by `/` anyway.
    static let separatorClass = "[/:?=&]"

    static func decodeList(_ json: String) throws -> [ContentBlockerRule] {
        try JSONDecoder().decode([ContentBlockerRule].self, from: Data(json.utf8))
    }

    static func encodeList(_ rules: [ContentBlockerRule]) throws -> String {
        let data = try JSONEncoder().encode(rules)
        return String(decoding: data, as: UTF8.self)
    }

    /// If this url-filter is exactly "host and everything below it" (`||host^`), the host.
    var anchoredHost: String? {
        let filter = trigger.urlFilter
        guard filter.hasPrefix(Self.hostAnchorPrefix), filter.hasSuffix(Self.separatorClass) else { return nil }
        let escaped = filter.dropFirst(Self.hostAnchorPrefix.count).dropLast(Self.separatorClass.count)
        let host = escaped.replacingOccurrences(of: #"\."#, with: ".")
        guard !host.isEmpty,
              host.unicodeScalars.allSatisfy({ CharacterSet.hostCharacters.contains($0) }) else { return nil }
        return host.lowercased()
    }
}

nonisolated extension CharacterSet {
    static let hostCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
}
