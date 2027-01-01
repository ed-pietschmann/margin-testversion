import AppKit
import Observation

/// Pinned sites shown as tiles at the top of the sidebar, like Zen's essentials. Shared by all
/// windows and kept in UserDefaults. Only normal tabs can be pinned; Tor pages never are.
@Observable
final class Favorites {
    static let shared = Favorites()
    static let limit = 12

    struct Item: Codable, Identifiable, Equatable {
        var id = UUID()
        var url: URL
        var title: String
        /// PNG of the site's icon at the time it was pinned.
        var icon: Data?

        var host: String? { url.host()?.lowercased() }
    }

    private(set) var items: [Item] = [] {
        didSet { save() }
    }

    private static let defaultsKey = "Favorites.items"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([Item].self, from: data) {
            items = decoded
        }
    }

    var isFull: Bool { items.count >= Self.limit }

    func contains(host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return items.contains { $0.host == host }
    }

    func item(forHost host: String?) -> Item? {
        guard let host = host?.lowercased() else { return nil }
        return items.first { $0.host == host }
    }

    /// Pins the tab's page. Ignores Tor tabs, empty tabs and sites already pinned.
    func add(_ tab: BrowserTab) {
        guard tab.kind.allowsPersistence, !isFull, let url = tab.url,
              url.scheme == "https" || url.scheme == "http",
              !contains(host: url.host()) else { return }
        items.append(Item(url: url, title: tab.displayTitle, icon: tab.favicon.flatMap(Self.png)))
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
    }

    func remove(host: String?) {
        guard let item = item(forHost: host) else { return }
        remove(item)
    }

    func move(_ item: Item, by offset: Int) {
        guard let index = items.firstIndex(of: item) else { return }
        let target = index + offset
        guard items.indices.contains(target) else { return }
        items.swapAt(index, target)
    }

    /// Stores a fresher icon once a pinned site shows one.
    func updateIcon(_ image: NSImage, forHost host: String?) {
        guard let index = items.firstIndex(where: { $0.host == host?.lowercased() }),
              items[index].icon == nil, let png = Self.png(image) else { return }
        items[index].icon = png
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }

    static func png(_ image: NSImage) -> Data? {
        let size = NSSize(width: 64, height: 64)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
