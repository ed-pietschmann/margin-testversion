import Observation
import SwiftUI

/// Zen-style workspaces: separate sets of tabs with their own name, symbol and color. The list
/// is shared by all windows and kept in UserDefaults; tabs themselves are not persisted.
@Observable
final class Workspaces {
    static let shared = Workspaces()

    struct Item: Codable, Identifiable, Equatable {
        var id = UUID()
        var name: String
        var symbol: String
        var color: WorkspaceColor

        /// Wash over the window frame: none for the Pilcr-orange default, so orange stays an
        /// accent and the frame stays near-black.
        var frameTint: Color? { color == .accent ? nil : color.color }
    }

    private(set) var items: [Item] = [] {
        didSet { save() }
    }

    static let symbols = [
        "house", "briefcase", "book", "graduationcap", "hammer", "paintbrush",
        "cart", "gamecontroller", "film", "leaf", "star", "heart",
    ]

    private static let defaultsKey = "Workspaces.items"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([Item].self, from: data), !decoded.isEmpty {
            items = decoded
        } else {
            items = [Item(name: String(localized: "Start"), symbol: "house", color: .accent)]
        }
    }

    var first: Item { items[0] }

    func item(_ id: UUID?) -> Item? {
        items.first { $0.id == id }
    }

    /// Tabs whose workspace was deleted (maybe in another window) fall back to the first one.
    func resolve(_ id: UUID?) -> UUID {
        item(id)?.id ?? first.id
    }

    @discardableResult
    func add() -> Item {
        let used = Set(items.map(\.color))
        let color = WorkspaceColor.allCases.first { !used.contains($0) } ?? .accent
        let symbol = Self.symbols.first { s in !items.contains { $0.symbol == s } } ?? "star"
        let item = Item(name: String(localized: "Bereich \(items.count + 1)"), symbol: symbol, color: color)
        items.append(item)
        return item
    }

    func update(_ id: UUID, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    func remove(_ id: UUID) {
        guard items.count > 1 else { return }
        items.removeAll { $0.id == id }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }
}

/// Workspace colors. Purple is missing on purpose: it belongs to Tor.
enum WorkspaceColor: String, Codable, CaseIterable, Identifiable {
    case accent, blue, teal, green, yellow, orange, red, pink, gray

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .accent: Theme.accent
        case .blue: Color(nsColor: .systemBlue)
        case .teal: Color(nsColor: .systemTeal)
        case .green: Color(nsColor: .systemGreen)
        case .yellow: Color(nsColor: .systemYellow)
        case .orange: Color(nsColor: .systemOrange)
        case .red: Color(nsColor: .systemRed)
        case .pink: Color(nsColor: .systemPink)
        case .gray: Color(nsColor: .systemGray)
        }
    }

    var name: String {
        switch self {
        case .accent: String(localized: "Pilcr-Amber")
        case .blue: String(localized: "Blau")
        case .teal: String(localized: "Türkis")
        case .green: String(localized: "Grün")
        case .yellow: String(localized: "Gelb")
        case .orange: String(localized: "Orange")
        case .red: String(localized: "Rot")
        case .pink: String(localized: "Pink")
        case .gray: String(localized: "Grau")
        }
    }
}

/// A collapsible group of tabs in the sidebar. Lives in one window and one workspace.
struct TabFolder: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var isExpanded = true
    var workspaceID: UUID
}
