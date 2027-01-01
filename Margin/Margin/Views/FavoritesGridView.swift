import SwiftUI

/// Zen-style tiles for pinned sites at the top of the sidebar. A tile lights up while its site
/// is the page in front. The last tile pins the current page.
struct FavoritesGridView: View {
    let state: BrowserState
    private let favorites = Favorites.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        if !favorites.items.isEmpty || canPinCurrent {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(favorites.items) { item in
                    FavoriteTile(
                        item: item,
                        liveIcon: liveIcon(for: item),
                        isActive: activeHost == item.host,
                        canMoveLeft: item != favorites.items.first,
                        canMoveRight: item != favorites.items.last,
                        onOpen: { state.open(item) },
                        onMove: { favorites.move(item, by: $0) },
                        onRemove: { withAnimation(.easeOut(duration: 0.2)) { favorites.remove(item) } }
                    )
                }
                if canPinCurrent, let tab = state.selectedTab {
                    PinTile { withAnimation(.easeOut(duration: 0.2)) { favorites.add(tab) } }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
    }

    private var activeHost: String? {
        guard let tab = state.selectedTab, tab.kind == .standard else { return nil }
        return tab.url?.host()?.lowercased()
    }

    /// The pin tile shows for a normal page that isn't pinned yet.
    private var canPinCurrent: Bool {
        guard let tab = state.selectedTab, tab.kind.allowsPersistence, !favorites.isFull,
              let url = tab.url, url.scheme == "https" || url.scheme == "http" else { return false }
        return !favorites.contains(host: url.host())
    }

    /// An open tab's current favicon beats the stored one.
    private func liveIcon(for item: Favorites.Item) -> NSImage? {
        state.tabs.first { $0.kind == .standard && $0.url?.host()?.lowercased() == item.host }?.favicon
    }
}

private struct FavoriteTile: View {
    let item: Favorites.Item
    let liveIcon: NSImage?
    let isActive: Bool
    let canMoveLeft: Bool
    let canMoveRight: Bool
    let onOpen: () -> Void
    let onMove: (Int) -> Void
    let onRemove: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onOpen) {
            icon
                .frame(width: 20, height: 20)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                        .fill(isActive ? Theme.raisedFill : (isHovering ? Theme.hoverFill : Theme.fieldFill))
                        .shadow(color: .black.opacity(isActive ? 0.08 : 0), radius: 1.5, y: 0.5)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                        .strokeBorder(isActive ? Theme.accent.opacity(0.5) : .clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .contextMenu {
            Button("Öffnen", action: onOpen)
            Divider()
            Button("Nach links") { onMove(-1) }.disabled(!canMoveLeft)
            Button("Nach rechts") { onMove(1) }.disabled(!canMoveRight)
            Divider()
            Button("Aus Favoriten entfernen", action: onRemove)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let image = liveIcon ?? item.icon.flatMap(NSImage.init(data:)) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            // No icon yet: the site's initial in a soft square.
            Text(String((item.host ?? item.title).prefix(1)).uppercased())
                .font(Theme.font(12, weight: .semibold))
                .foregroundStyle(Theme.secondaryLabel)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.fieldFill))
        }
    }
}

/// Dashed tile that pins the current page.
private struct PinTile: View {
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "pin")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovering ? Theme.label : Theme.tertiaryLabel)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                        .strokeBorder(Theme.tertiaryLabel.opacity(isHovering ? 0.8 : 0.45),
                                      style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(String(localized: "Diese Seite als Favorit anheften"))
        .accessibilityLabel(String(localized: "Diese Seite als Favorit anheften"))
    }
}
