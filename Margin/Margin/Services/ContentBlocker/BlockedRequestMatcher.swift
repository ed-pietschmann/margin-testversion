import Foundation

/// Estimates which resource URLs on a page the compiled rule lists block, for the per-page
/// counter. WebKit has no public callback for blocked loads, so this mirrors the rules.
///
/// Built once per rule set, immutable and thread-safe; call it off the main actor.
/// - `||host^` rules (most of EasyPrivacy) are a hash lookup over the host and its parents.
/// - All other patterns are indexed by a literal token they require. A URL only runs the
///   regexes whose token's first three bytes occur in it, so each URL costs a few lookups.
///
/// Deliberate simplifications (it only feeds a counter, never blocking itself):
/// rules limited by `if-domain` and resource type are ignored, and "third-party" compares
/// the last two host labels instead of using the public suffix list.
nonisolated final class BlockedRequestMatcher: @unchecked Sendable {
    private struct Pattern {
        let regex: NSRegularExpression
        /// Lowercased literal that must occur in the URL; empty when none could be found.
        let token: [UInt8]
        let thirdPartyOnly: Bool
    }

    private struct PatternIndex {
        var patterns: [Pattern] = []
        var byKey: [UInt32: [Int]] = [:]
        var unindexed: [Int] = []

        mutating func add(_ filter: String, caseSensitive: Bool, thirdPartyOnly: Bool) {
            guard let regex = try? NSRegularExpression(
                pattern: filter,
                options: caseSensitive ? [] : [.caseInsensitive]
            ) else { return }
            let token = BlockedRequestMatcher.requiredToken(of: filter)
            patterns.append(Pattern(regex: regex, token: token, thirdPartyOnly: thirdPartyOnly))
            let index = patterns.count - 1
            if token.count >= 3 {
                byKey[BlockedRequestMatcher.key(token, at: 0), default: []].append(index)
            } else {
                unindexed.append(index)
            }
        }

        func matches(url: String, lowered: [UInt8], isThirdParty: Bool) -> Bool {
            let range = NSRange(url.startIndex..., in: url)
            func test(_ index: Int) -> Bool {
                let pattern = patterns[index]
                if pattern.thirdPartyOnly && !isThirdParty { return false }
                return pattern.regex.firstMatch(in: url, range: range) != nil
            }
            if unindexed.contains(where: test) { return true }
            guard lowered.count >= 3 else { return false }
            for position in 0...(lowered.count - 3) {
                guard let candidates = byKey[BlockedRequestMatcher.key(lowered, at: position)] else { continue }
                for index in candidates {
                    let token = patterns[index].token
                    guard position + token.count <= lowered.count,
                          lowered[position..<(position + token.count)].elementsEqual(token) else { continue }
                    if test(index) { return true }
                }
            }
            return false
        }
    }

    /// host → true if the rule only applies to third-party loads.
    private let blockedHosts: [String: Bool]
    private let allowedHosts: Set<String>
    private let blockPatterns: PatternIndex
    private let exceptionPatterns: PatternIndex

    init(rules: [ContentBlockerRule]) {
        var blockedHosts: [String: Bool] = [:]
        var allowedHosts: Set<String> = []
        var blockPatterns = PatternIndex()
        var exceptionPatterns = PatternIndex()

        for rule in rules where rule.trigger.ifDomain == nil {
            let caseSensitive = rule.trigger.urlFilterIsCaseSensitive == true
            let filter = rule.trigger.urlFilter
            switch rule.action.type {
            case .block:
                if rule.trigger.loadType == ["first-party"] { continue }
                let thirdPartyOnly = rule.trigger.loadType == ["third-party"]
                if let host = rule.anchoredHost {
                    blockedHosts[host] = (blockedHosts[host] ?? true) && thirdPartyOnly
                } else {
                    blockPatterns.add(filter, caseSensitive: caseSensitive, thirdPartyOnly: thirdPartyOnly)
                }
            case .ignorePreviousRules:
                if filter == ".*" { continue }
                if let host = rule.anchoredHost {
                    allowedHosts.insert(host)
                } else {
                    exceptionPatterns.add(filter, caseSensitive: caseSensitive, thirdPartyOnly: false)
                }
            default:
                continue
            }
        }

        self.blockedHosts = blockedHosts
        self.allowedHosts = allowedHosts
        self.blockPatterns = blockPatterns
        self.exceptionPatterns = exceptionPatterns
    }

    /// Number of `urls` that would be blocked on a page served from `pageHost`.
    func countBlocked(_ urls: [String], pageHost: String?) -> Int {
        let pageSite = pageHost.map { Self.site($0.lowercased()) }
        return urls.reduce(0) { count, url in
            isBlocked(url, pageSite: pageSite) ? count + 1 : count
        }
    }

    func isBlocked(_ url: String, pageSite: String?) -> Bool {
        guard let host = URLComponents(string: url)?.host?.lowercased() else { return false }
        let isThirdParty = pageSite.map { Self.site(host) != $0 } ?? true
        let lowered = Array(url.lowercased().utf8)

        var blocked = false
        if let thirdPartyOnly = Self.lookup(host, { blockedHosts[$0] }) {
            blocked = !thirdPartyOnly || isThirdParty
        }
        if !blocked {
            blocked = blockPatterns.matches(url: url, lowered: lowered, isThirdParty: isThirdParty)
        }
        guard blocked else { return false }
        if Self.lookup(host, { allowedHosts.contains($0) ? true : nil }) != nil { return false }
        return !exceptionPatterns.matches(url: url, lowered: lowered, isThirdParty: isThirdParty)
    }

    // MARK: Helpers

    /// Looks up the host and each parent domain ("a.b.c.com" → "b.c.com" → "c.com").
    private static func lookup<Value>(_ host: String, _ find: (String) -> Value?) -> Value? {
        var candidate = Substring(host)
        while true {
            if let value = find(String(candidate)) { return value }
            guard let dot = candidate.firstIndex(of: ".") else { return nil }
            candidate = candidate[candidate.index(after: dot)...]
        }
    }

    private static func site(_ host: String) -> String {
        host.split(separator: ".").suffix(2).joined(separator: ".")
    }

    private static func key(_ bytes: [UInt8], at position: Int) -> UInt32 {
        UInt32(bytes[position]) << 16 | UInt32(bytes[position + 1]) << 8 | UInt32(bytes[position + 2])
    }

    /// The longest literal run a URL must contain for `pattern` to match. Runs inside groups
    /// or character classes, and characters made optional by a quantifier, do not count.
    static func requiredToken(of pattern: String) -> [UInt8] {
        let chars = Array(pattern.lowercased().utf8)
        var best: [UInt8] = []
        var run: [UInt8] = []
        var groupDepth = 0
        var inClass = false
        var index = 0

        func endRun() {
            if run.count > best.count { best = run }
            run = []
        }

        while index < chars.count {
            let char = chars[index]
            if inClass {
                if char == UInt8(ascii: "\\") { index += 1 } else if char == UInt8(ascii: "]") { inClass = false }
                index += 1
                continue
            }
            switch char {
            case UInt8(ascii: "\\"):
                // Escaped literal: part of the run when it is in a required position.
                if index + 1 < chars.count, groupDepth == 0 {
                    run.append(chars[index + 1])
                } else {
                    endRun()
                }
                index += 2
                continue
            case UInt8(ascii: "["):
                endRun()
                inClass = true
            case UInt8(ascii: "("):
                endRun()
                groupDepth += 1
            case UInt8(ascii: ")"):
                groupDepth = max(0, groupDepth - 1)
            case UInt8(ascii: "?"), UInt8(ascii: "*"):
                // The previous character is optional.
                if !run.isEmpty { run.removeLast() }
                endRun()
            case UInt8(ascii: "+"):
                endRun()
            case UInt8(ascii: "."), UInt8(ascii: "^"), UInt8(ascii: "$"), UInt8(ascii: "|"):
                endRun()
            default:
                if groupDepth == 0 { run.append(char) } else { endRun() }
            }
            index += 1
        }
        endRun()
        return best
    }
}
