import Foundation

/// The search engines Margin offers, plus one the user enters as a URL template.
enum SearchEngine: String, CaseIterable, Identifiable {
    case duckDuckGo, startpage, ecosia, brave, qwant, google, bing, custom

    static let key = "Search.engine"
    static let customTemplateKey = "Search.customTemplate"
    /// Stands for the search terms in a template.
    static let placeholder = "%s"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .startpage: "Startpage"
        case .ecosia: "Ecosia"
        case .brave: "Brave Search"
        case .qwant: "Qwant"
        case .google: "Google"
        case .bing: "Bing"
        case .custom: String(localized: "Eigene")
        }
    }

    /// Search URL with `%s` for the terms. `nil` for `.custom`, whose template is the user's.
    var template: String? {
        switch self {
        case .duckDuckGo: "https://duckduckgo.com/?q=%s"
        case .startpage: "https://www.startpage.com/do/search?q=%s"
        case .ecosia: "https://www.ecosia.org/search?q=%s"
        case .brave: "https://search.brave.com/search?q=%s"
        case .qwant: "https://www.qwant.com/?q=%s"
        case .google: "https://www.google.com/search?q=%s"
        case .bing: "https://www.bing.com/search?q=%s"
        case .custom: nil
        }
    }

    /// The engine the user picked; DuckDuckGo until they pick another.
    static var current: SearchEngine {
        SearchEngine(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .duckDuckGo
    }

    /// Name shown in the address field. A broken custom template searches with DuckDuckGo,
    /// so the field says so.
    static var currentName: String {
        let engine = current
        if engine == .custom {
            return customHost ?? SearchEngine.duckDuckGo.name
        }
        return engine.name
    }

    /// Host of a valid custom template, e.g. "search.example.org".
    static var customHost: String? {
        guard let template = UserDefaults.standard.string(forKey: customTemplateKey),
              isValid(template: template) else { return nil }
        return URL(string: template.replacingOccurrences(of: placeholder, with: "x"))?.host()
    }

    /// A template must be an http(s) address with a host and the `%s` placeholder.
    static func isValid(template: String) -> Bool {
        let trimmed = template.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains(placeholder),
              let url = URL(string: trimmed.replacingOccurrences(of: placeholder, with: "x")),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host() != nil else { return false }
        return true
    }

    /// Search URL for the picked engine.
    static func searchURL(for query: String) -> URL? {
        let engine = current
        var template = engine.template ?? ""
        if engine == .custom {
            let custom = UserDefaults.standard.string(forKey: customTemplateKey) ?? ""
            template = isValid(template: custom) ? custom.trimmingCharacters(in: .whitespaces) : ""
        }
        if template.isEmpty { template = SearchEngine.duckDuckGo.template! }
        // Encode everything that has a meaning inside a query string.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/;")
        guard let terms = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: template.replacingOccurrences(of: placeholder, with: terms))
    }
}

/// Turns what the user typed into the address bar into a URL: either the address itself
/// or a search.
enum AddressResolver {
    static func resolve(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if text.rangeOfCharacter(from: .whitespaces) == nil {
            let lower = text.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("about:") {
                if let url = URL(string: text) { return url }
            }
            if looksLikeLocalHost(lower), let url = URL(string: "http://" + text) {
                return url
            }
            if looksLikeDomain(lower), let url = URL(string: "https://" + text) {
                return url
            }
        }
        return SearchEngine.searchURL(for: text)
    }

    private static func looksLikeLocalHost(_ text: String) -> Bool {
        let host = hostPart(of: text)
        if host == "localhost" || host.hasSuffix(".localhost") { return true }
        let octets = host.split(separator: ".")
        return octets.count == 4 && octets.allSatisfy { UInt8($0) != nil }
    }

    private static func looksLikeDomain(_ text: String) -> Bool {
        let host = hostPart(of: text)
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }),
              let tld = labels.last, tld.count >= 2 else { return false }
        return tld.allSatisfy { $0.isLetter } || tld.hasPrefix("xn--")
    }

    /// "example.com:8080/path?q" → "example.com"
    private static func hostPart(of text: String) -> String {
        let beforePath = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        return beforePath.split(separator: ":", maxSplits: 1).first.map(String.init) ?? beforePath
    }
}
