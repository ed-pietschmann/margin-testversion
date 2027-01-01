import AppKit
import Observation

/// The last pages visited in normal tabs, for "Zuletzt besucht" on the start page. Kept on
/// this Mac only (UserDefaults); incognito and Tor tabs never add to it.
@Observable
final class RecentVisits {
    static let shared = RecentVisits()
    private static let limit = 24
    private static let defaultsKey = "RecentVisits.items"

    struct Visit: Codable, Identifiable, Equatable {
        var id = UUID()
        var url: URL
        var title: String
        var date: Date
        /// PNG of the site's icon, when one was loaded.
        var icon: Data?

        var host: String? { url.host()?.lowercased() }
    }

    private(set) var items: [Visit] = [] {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([Visit].self, from: data) {
            items = decoded
        }
    }

    /// Records a finished page load. The same address moves to the top instead of repeating.
    func record(url: URL, title: String) {
        guard url.scheme == "https" || url.scheme == "http" else { return }
        var visit = items.first { $0.url == url } ?? Visit(url: url, title: title, date: .now)
        visit.date = .now
        if !title.isEmpty { visit.title = title }
        var updated = items.filter { $0.url != url }
        updated.insert(visit, at: 0)
        items = Array(updated.prefix(Self.limit))
    }

    /// Stores the icon on every visit of the host that has none yet.
    func updateIcon(_ image: NSImage, forHost host: String?) {
        guard let host = host?.lowercased(),
              items.contains(where: { $0.host == host && $0.icon == nil }),
              let data = Favorites.png(image) else { return }
        items = items.map { $0.host == host && $0.icon == nil ? { var v = $0; v.icon = data; return v }($0) : $0 }
    }

    func remove(_ visit: Visit) {
        items.removeAll { $0.id == visit.id }
    }

    func removeAll() {
        items = []
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }
}
