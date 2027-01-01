import Foundation

nonisolated struct FilterConversionResult: Sendable {
    var rules: [ContentBlockerRule]
    /// Filter lines that were not comments or headers.
    var filterCount: Int
    /// Filters WebKit cannot express (scriptlets, rewrite, regex alternation, …).
    var skippedCount: Int
}

/// Converts filter list text into content blocker rules.
nonisolated protocol AdblockFilterConverter: Sendable {
    /// Bump when the output changes, so cached conversions are redone from the raw list.
    var version: Int { get }
    func convert(_ filterText: String) -> FilterConversionResult
}

/// Native converter for Adblock Plus filter syntax (EasyList, EasyPrivacy) to WebKit
/// content blocker rules. Pure and thread-safe; run it off the main actor.
///
/// Supported:
/// - network filters with `||`, `|`, `^`, `*`, simple `/regex/`
/// - options: resource types (also negated), `third-party`/`first-party`, `domain=`,
///   `match-case`, `popup`, `subdocument`, `document`
/// - `@@` exceptions → `ignore-previous-rules`; `@@||host^$document` → whole-site allowlist
/// - element hiding `##` (generic and per domain) including `#@#` exceptions
///
/// Skipped (no WebKit equivalent): extended CSS (`#?#`), scriptlets (`#$#`, `##+js`),
/// `rewrite`, `csp`, `redirect`, `removeparam`, `generichide` and friends, regexes using
/// alternation, quantifier ranges or character class shortcuts.
nonisolated struct AdblockPlusConverter: AdblockFilterConverter {
    let version = 1
    /// Generic hiding selectors per rule. Smaller chunks limit the damage of one selector
    /// WebKit cannot parse, which invalidates its whole selector list.
    var genericSelectorChunkSize = 100

    func convert(_ filterText: String) -> FilterConversionResult {
        var builder = Builder()

        for rawLine in filterText.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("!") || line.hasPrefix("[") { continue }
            builder.filterCount += 1
            if !builder.add(line) { builder.skippedCount += 1 }
        }

        let rules = builder.genericHidingRules(chunkSize: genericSelectorChunkSize)
            + builder.domainHidingRules(chunkSize: genericSelectorChunkSize)
            + builder.blockRules
            + builder.exceptionRules
        return FilterConversionResult(
            rules: rules,
            filterCount: builder.filterCount,
            skippedCount: builder.skippedCount
        )
    }
}

// MARK: - Builder

private nonisolated struct Builder {
    var filterCount = 0
    var skippedCount = 0

    var blockRules: [ContentBlockerRule] = []
    var exceptionRules: [ContentBlockerRule] = []

    private var genericSelectors: [String] = []
    private var genericSelectorSet: Set<String> = []
    private var domainHiding: [(selector: String, include: [String], exclude: [String])] = []
    /// Selector → domains where it must not apply. "" means everywhere.
    private var hidingExceptions: [String: Set<String>] = [:]

    private static let unsupportedCosmeticMarkers = ["#?#", "#$#", "#@$#", "#@?#", "##+js", "#%#", "#@%#", "##^", "$$"]
    private static let unsupportedPseudoClasses = [
        ":-abp-", ":contains(", ":has-text(", ":xpath(", ":matches-css", ":upward(", ":remove(",
        ":style(", ":min-text-length(", ":watch-attr(", ":matches-path(", ":others(", ":if(",
        ":if-not(", ":nth-ancestor(", ":matches-attr(", ":matches-property(", ":-webkit-",
    ]

    /// Returns false when the filter was skipped.
    mutating func add(_ line: String) -> Bool {
        if Self.unsupportedCosmeticMarkers.contains(where: line.contains) { return false }

        if let range = line.range(of: "#@#") {
            return addHidingException(domains: line[..<range.lowerBound], selector: line[range.upperBound...])
        }
        if let range = line.range(of: "##") {
            let domains = line[..<range.lowerBound]
            // "##" inside a URL pattern (rare) would carry URL characters before it.
            if !domains.contains(where: { "/|$^*".contains($0) }) {
                return addHiding(domains: domains, selector: line[range.upperBound...])
            }
        }
        return addNetworkFilter(line)
    }

    // MARK: Element hiding

    private mutating func addHiding(domains: Substring, selector rawSelector: Substring) -> Bool {
        let selector = rawSelector.trimmingCharacters(in: .whitespaces)
        guard Self.isSupportedSelector(selector) else { return false }

        if domains.isEmpty {
            if genericSelectorSet.insert(selector).inserted { genericSelectors.append(selector) }
            return true
        }
        guard let parsed = Self.parseDomains(domains, separator: ","), !parsed.isEmpty else { return false }
        domainHiding.append((selector, parsed.include, parsed.exclude))
        return true
    }

    private mutating func addHidingException(domains: Substring, selector rawSelector: Substring) -> Bool {
        let selector = rawSelector.trimmingCharacters(in: .whitespaces)
        if domains.isEmpty {
            hidingExceptions[selector, default: []].insert("")
            return true
        }
        guard let parsed = Self.parseDomains(domains, separator: ","), !parsed.include.isEmpty else { return false }
        hidingExceptions[selector, default: []].formUnion(parsed.include)
        return true
    }

    func genericHidingRules(chunkSize: Int) -> [ContentBlockerRule] {
        var plain: [String] = []
        var rules: [ContentBlockerRule] = []

        for selector in genericSelectors {
            let exceptions = hidingExceptions[selector] ?? []
            if exceptions.contains("") { continue }
            if exceptions.isEmpty {
                plain.append(selector)
            } else {
                rules.append(Self.hidingRule(selector, unlessDomain: exceptions.sorted()))
            }
        }

        for start in stride(from: 0, to: plain.count, by: chunkSize) {
            let chunk = plain[start..<min(start + chunkSize, plain.count)]
            rules.append(Self.hidingRule(chunk.joined(separator: ", ")))
        }
        return rules
    }

    func domainHidingRules(chunkSize: Int) -> [ContentBlockerRule] {
        // Group selectors with identical domain conditions into one rule.
        var groups: [String: (ifDomain: [String]?, unlessDomain: [String]?, selectors: [String])] = [:]
        var order: [String] = []

        for entry in domainHiding {
            let exceptions = hidingExceptions[entry.selector] ?? []
            if exceptions.contains("") { continue }

            var ifDomain: [String]?
            var unlessDomain: [String]?
            if entry.include.isEmpty {
                unlessDomain = Array(Set(entry.exclude).union(exceptions)).sorted()
            } else {
                let remaining = entry.include.filter { !exceptions.contains($0) }
                if remaining.isEmpty { continue }
                ifDomain = remaining.sorted()
            }

            let key = (ifDomain ?? []).joined(separator: ",") + "|" + (unlessDomain ?? []).joined(separator: ",")
            if groups[key] == nil {
                groups[key] = (ifDomain, unlessDomain, [])
                order.append(key)
            }
            groups[key]?.selectors.append(entry.selector)
        }

        var rules: [ContentBlockerRule] = []
        for key in order {
            guard let group = groups[key] else { continue }
            for start in stride(from: 0, to: group.selectors.count, by: chunkSize) {
                let chunk = group.selectors[start..<min(start + chunkSize, group.selectors.count)]
                rules.append(Self.hidingRule(
                    chunk.joined(separator: ", "),
                    ifDomain: group.ifDomain,
                    unlessDomain: group.unlessDomain
                ))
            }
        }
        return rules
    }

    private static func hidingRule(
        _ selector: String,
        ifDomain: [String]? = nil,
        unlessDomain: [String]? = nil
    ) -> ContentBlockerRule {
        ContentBlockerRule(
            trigger: .init(urlFilter: ".*", ifDomain: ifDomain, unlessDomain: unlessDomain),
            action: .init(type: .cssDisplayNone, selector: selector)
        )
    }

    private static func isSupportedSelector(_ selector: String) -> Bool {
        guard !selector.isEmpty, selector.unicodeScalars.allSatisfy(\.isASCII) else { return false }
        let lower = selector.lowercased()
        return !unsupportedPseudoClasses.contains(where: lower.contains)
    }

    // MARK: Network filters

    private static let typeMap: [String: String] = [
        "script": "script",
        "image": "image",
        "stylesheet": "style-sheet", "css": "style-sheet",
        "font": "font",
        "media": "media", "object": "media",
        "xmlhttprequest": "raw", "xhr": "raw", "websocket": "raw", "other": "raw", "ping": "raw",
        "popup": "popup",
        "subdocument": subdocumentType, "frame": subdocumentType,
    ]
    private static let subdocumentType = "#subdocument"
    private static let topDocumentType = "#document"
    private static let allTypes: Set<String> = [
        "script", "image", "style-sheet", "font", "media", "raw", subdocumentType,
    ]
    private static let exceptionOnlyOptions: Set<String> = [
        "elemhide", "ehide", "generichide", "ghide", "genericblock", "specifichide", "shide", "content",
    ]

    private mutating func addNetworkFilter(_ line: String) -> Bool {
        var filter = Substring(line)
        let isException = filter.hasPrefix("@@")
        if isException { filter = filter.dropFirst(2) }

        var pattern = filter
        var options: [Substring] = []
        if let dollar = filter.lastIndex(of: "$") {
            let optionText = filter[filter.index(after: dollar)...]
            if !optionText.isEmpty, !optionText.contains("/") {
                pattern = filter[..<dollar]
                options = optionText.split(separator: ",")
            }
        }

        var types: Set<String> = []
        var negatedTypes: Set<String> = []
        var thirdParty: Bool?
        var ifDomain: [String] = []
        var unlessDomain: [String] = []
        var matchCase = false
        var isDocumentException = false

        for option in options {
            let lower = option.lowercased()
            let negated = lower.hasPrefix("~")
            let name = negated ? String(lower.dropFirst()) : lower

            if name.hasPrefix("domain=") {
                guard let domains = Self.parseDomains(Substring(name.dropFirst(7)), separator: "|") else { return false }
                if domains.isEmpty { return false }
                ifDomain = domains.include
                unlessDomain = domains.exclude
                continue
            }
            switch name {
            case "third-party", "3p": thirdParty = !negated
            case "first-party", "1p": thirdParty = negated
            case "match-case": matchCase = true
            case "important", "collapse": continue
            case "document", "doc":
                if isException { isDocumentException = true } else if negated { return false } else { types.insert(Self.topDocumentType) }
            default:
                if Self.exceptionOnlyOptions.contains(name) { return false }
                guard let mapped = Self.typeMap[name] else { return false }
                if negated { negatedTypes.insert(mapped) } else { types.insert(mapped) }
            }
        }

        let action: ContentBlockerRule.Action.Kind = isException ? .ignorePreviousRules : .block

        if isDocumentException {
            // @@||host^$document: allow everything on that site.
            guard let host = Self.anchoredHost(of: pattern) else { return false }
            exceptionRules.append(ContentBlockerRule(
                trigger: .init(urlFilter: ".*", ifDomain: ["*" + host]),
                action: .init(type: .ignorePreviousRules)
            ))
            return true
        }

        guard let urlFilter = URLFilterTranslator.translate(pattern) else { return false }
        // A block rule matching every URL everywhere would break the web.
        if urlFilter == ".*", ifDomain.isEmpty, !isException { return false }

        var resolvedTypes: Set<String>?
        if !types.isEmpty {
            resolvedTypes = types.subtracting(negatedTypes)
            if resolvedTypes?.isEmpty == true { return false }
        } else if !negatedTypes.isEmpty {
            resolvedTypes = Self.allTypes.subtracting(negatedTypes)
        }

        let base = ContentBlockerRule.Trigger(
            urlFilter: urlFilter,
            urlFilterIsCaseSensitive: matchCase ? true : nil,
            loadType: thirdParty.map { [$0 ? "third-party" : "first-party"] },
            ifDomain: ifDomain.isEmpty ? nil : ifDomain,
            unlessDomain: ifDomain.isEmpty && !unlessDomain.isEmpty ? unlessDomain : nil
        )

        var triggers: [ContentBlockerRule.Trigger] = []
        if let resolvedTypes {
            let plain = resolvedTypes.subtracting([Self.subdocumentType, Self.topDocumentType])
            if !plain.isEmpty {
                var trigger = base
                trigger.resourceType = plain.sorted()
                triggers.append(trigger)
            }
            if resolvedTypes.contains(Self.subdocumentType) {
                var trigger = base
                trigger.resourceType = ["document"]
                trigger.loadContext = ["child-frame"]
                triggers.append(trigger)
            }
            if resolvedTypes.contains(Self.topDocumentType) {
                var trigger = base
                trigger.resourceType = ["document"]
                trigger.loadContext = ["top-frame"]
                triggers.append(trigger)
            }
        } else {
            triggers.append(base)
        }

        let rules = triggers.map { ContentBlockerRule(trigger: $0, action: .init(type: action)) }
        if isException { exceptionRules += rules } else { blockRules += rules }
        return true
    }

    private static func anchoredHost(of pattern: Substring) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        var host = pattern.dropFirst(2)
        if host.hasSuffix("^") { host = host.dropLast() }
        let value = host.lowercased()
        guard !value.isEmpty, value.unicodeScalars.allSatisfy({ CharacterSet.hostCharacters.contains($0) }) else { return nil }
        return value
    }

    // MARK: Domains

    /// Parses "a.com,~b.a.com" into WebKit domain lists ("*a.com" also matches subdomains).
    /// Returns nil when an included domain cannot be expressed (IDN, `example.*`).
    static func parseDomains(_ text: Substring, separator: Character) -> (include: [String], exclude: [String], isEmpty: Bool)? {
        var include: [String] = []
        var exclude: [String] = []
        for raw in text.split(separator: separator) {
            var domain = raw.trimmingCharacters(in: .whitespaces).lowercased()
            let negated = domain.hasPrefix("~")
            if negated { domain.removeFirst() }
            let valid = !domain.isEmpty
                && !domain.hasSuffix(".*")
                && domain.unicodeScalars.allSatisfy { CharacterSet.hostCharacters.contains($0) }
            if !valid {
                if negated { continue } // dropping an exclusion only widens the rule slightly
                return nil
            }
            if negated { exclude.append("*" + domain) } else { include.append("*" + domain) }
        }
        return (include, exclude, include.isEmpty && exclude.isEmpty)
    }
}

// MARK: - URL filter translation

/// Translates ABP URL patterns into the regex subset WebKit content blockers accept:
/// `.`, `*`, `+`, `?`, character classes, groups, `^` at the start, `$` at the end.
/// No alternation, no `{n,m}`, no `\d`/`\w`/`\s`/`\b`, ASCII only.
nonisolated enum URLFilterTranslator {
    static func translate(_ pattern: Substring) -> String? {
        if pattern.count > 2, pattern.hasPrefix("/"), pattern.hasSuffix("/") {
            let regex = String(pattern.dropFirst().dropLast())
            return isSupportedRegex(regex) ? regex : nil
        }

        var rest = pattern
        var output = ""
        if rest.hasPrefix("||") {
            output = ContentBlockerRule.hostAnchorPrefix
            rest = rest.dropFirst(2)
            if rest.isEmpty { return nil }
        } else if rest.hasPrefix("|") {
            output = "^"
            rest = rest.dropFirst()
        }

        var anchoredEnd = false
        if rest.hasSuffix("|") {
            anchoredEnd = true
            rest = rest.dropLast()
        }

        var body = ""
        for scalar in rest.unicodeScalars {
            guard scalar.isASCII else { return nil }
            switch scalar {
            case "*": body += ".*"
            case "^": body += ContentBlockerRule.separatorClass
            case "|": return nil
            case ".", "+", "?", "$", "{", "}", "(", ")", "[", "]", "\\", "/":
                body += "\\" + String(scalar)
            default:
                body.unicodeScalars.append(scalar)
            }
        }

        // Leading/trailing wildcards are implicit in a url-filter.
        if output.isEmpty { while body.hasPrefix(".*") { body.removeFirst(2) } }
        if !anchoredEnd { while body.hasSuffix(".*") { body.removeLast(2) } }

        output += body
        if anchoredEnd { output += "$" }
        return output.isEmpty ? ".*" : output
    }

    static func isSupportedRegex(_ regex: String) -> Bool {
        guard !regex.isEmpty, regex.unicodeScalars.allSatisfy(\.isASCII) else { return false }
        let chars = Array(regex)
        var inClass = false
        var index = 0
        while index < chars.count {
            let char = chars[index]
            switch char {
            case "\\":
                guard index + 1 < chars.count else { return false }
                if chars[index + 1].isLetter || chars[index + 1].isNumber { return false }
                index += 2
                continue
            case "[":
                if inClass { return false }
                inClass = true
            case "]":
                inClass = false
            case "|", "{", "}":
                if !inClass { return false }
            case "(":
                if !inClass, index + 1 < chars.count, chars[index + 1] == "?" { return false }
            case "^":
                let atStart = index == 0
                let negatesClass = inClass && index > 0 && chars[index - 1] == "["
                if !atStart && !negatesClass { return false }
            case "$":
                if !inClass && index != chars.count - 1 { return false }
            default:
                break
            }
            index += 1
        }
        return !inClass
    }
}
