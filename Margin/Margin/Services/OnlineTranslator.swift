import Foundation

/// Online page translation through the same Google service Chrome uses, without an account.
/// Only for normal tabs and only while the page's language is not on the Mac yet; once it is,
/// Margin translates on the device. The service is unofficial: if it goes away or refuses,
/// local translation keeps working.
enum OnlineTranslator {
    static let key = "Translation.online"

    /// The user's switch, default on. Private and Tor tabs ignore it and stay on the Mac.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Translates `texts` in order into `target` (a language code like "de"). Google detects
    /// the source itself unless `source` names it. Split into batches under its request size limit, up to six at once.
    static func translate(_ texts: [String], from source: String? = nil, to target: String) async throws -> [String] {
        var batches: [Range<Int>] = []
        var lower = 0, length = 0
        for (index, text) in texts.enumerated() {
            if index > lower, index - lower >= 60 || length + text.count > 4_500 {
                batches.append(lower ..< index)
                lower = index
                length = 0
            }
            length += text.count
        }
        if lower < texts.count { batches.append(lower ..< texts.count) }

        var result = texts
        try await withThrowingTaskGroup(of: (Range<Int>, [String]).self) { group in
            var next = 0
            func addNext() {
                guard next < batches.count else { return }
                let range = batches[next]
                next += 1
                group.addTask { (range, try await request(Array(texts[range]), from: source, to: target)) }
            }
            for _ in 0 ..< min(6, batches.count) { addNext() }
            while let (range, translated) = try await group.next() {
                result.replaceSubrange(range, with: translated)
                addNext()
            }
        }
        return result
    }

    private static func request(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/t")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: source ?? "auto"),
            URLQueryItem(name: "tl", value: target),
            URLQueryItem(name: "format", value: "text"),
        ]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = texts.map { "q=" + formEncode($0) }.joined(separator: "&").data(using: .utf8)
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw Failure(message: status == 429
                ? String(localized: "Online-Übersetzung gerade gesperrt, zu viele Anfragen. Gleich noch mal versuchen.")
                : String(localized: "Online-Übersetzung nicht erreichbar (Fehler \(status))."))
        }
        // With automatic detection every entry is [translation, detected language];
        // with a named source language it is the plain translation.
        guard let items = try JSONSerialization.jsonObject(with: data) as? [Any], items.count == texts.count else {
            throw Failure(message: String(localized: "Online-Übersetzung hat unerwartet geantwortet."))
        }
        return items.enumerated().map { index, item in
            if let pair = item as? [Any], let text = pair.first as? String { return text }
            return item as? String ?? texts[index]
        }
    }

    private static func formEncode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
