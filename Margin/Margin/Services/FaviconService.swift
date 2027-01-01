import AppKit

/// Loads and caches favicons for standard tabs. Never used for Tor tabs, because the
/// download would bypass the Tor proxy.
final class FaviconService {
    static let shared = FaviconService()

    private var cache: [URL: NSImage] = [:]
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()

    private static let maxBytes = 512 * 1024

    func icon(at url: URL) async -> NSImage? {
        if let cached = cache[url] { return cached }
        guard url.scheme == "https" || url.scheme == "http" else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count <= Self.maxBytes,
                  let image = NSImage(data: data) else { return nil }
            cache[url] = image
            return image
        } catch {
            return nil
        }
    }

    static func fallbackURL(for pageURL: URL) -> URL? {
        guard let scheme = pageURL.scheme, let host = pageURL.host else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = pageURL.port
        components.path = "/favicon.ico"
        return components.url
    }
}
