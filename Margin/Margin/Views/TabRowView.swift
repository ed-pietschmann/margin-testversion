import SwiftUI

/// One tab in the sidebar: favicon, title, and a close button on hover. The selected tab gets a
/// soft rounded fill; Tor tabs carry a purple "Tor" tag and a purple fill when selected.
struct TabRowView: View {
    let tab: BrowserTab
    let state: BrowserState
    /// Tabs inside a folder sit a step to the right.
    var indent: CGFloat = 0

    private var isSelected: Bool { tab.id == state.selectedTabID }
    private var isInSplit: Bool { state.isInSplit(tab) }
    private func onSelect() { state.select(tab) }
    private func onClose() { state.close(tab) }

    @State private var isHovering = false
    @State private var isDropTarget = false

    var body: some View {
        HStack(spacing: 9) {
            icon
                .frame(width: 16, height: 16)
                .saturation(tab.isAsleep ? 0 : 1)
                .opacity(tab.isAsleep ? 0.6 : 1)
                .help(tab.isAsleep ? String(localized: "Schläft, um Speicher zu sparen. Wacht beim Anklicken auf.") : "")

            Text(tab.displayTitle)
                .font(Theme.font(13, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? Theme.label : Theme.label.opacity(tab.isAsleep ? 0.5 : 0.85))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if isInSplit && !isHovering {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiaryLabel)
                    .help(String(localized: "In geteilter Ansicht"))
            }

            // The slot only grows to the left, so icon and title never shift on hover.
            ZStack(alignment: .trailing) {
                if tab.kind.isTor && !isHovering {
                    TorTag()
                } else if tab.kind.isIncognito && !isHovering {
                    IncognitoTag()
                        .help(String(localized: "Inkognito-Tab: nichts wird gespeichert"))
                }
                if isHovering {
                    HStack(spacing: 2) {
                    if state.canSleep(tab) {
                        Button { withAnimation(.easeOut(duration: 0.2)) { state.sleepNow(tab) } } label: {
                            Image(systemName: "moon.zzz")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(ChromeButtonStyle())
                        .frame(width: 20, height: 20)
                        .help(String(localized: "Schlafen legen: gibt Speicher frei, die Seite wacht beim Anklicken wieder auf"))
                        .accessibilityLabel(String(localized: "Tab schlafen legen"))
                    }
                    // Next to the close button, so it stays put when the sleep button goes away.
                    if isInSplit || !isSelected { splitButton }
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(ChromeButtonStyle())
                    .frame(width: 20, height: 20)
                    .help(String(localized: "Tab schließen (⌘W)"))
                    .accessibilityLabel(String(localized: "Tab schließen"))
                    }
                }
            }
            // Incognito's label is wider than Tor's; its slot grows so the tag never clips.
            .frame(width: tab.kind.isIncognito ? 70 : isHovering ? 64 : 44, alignment: .trailing)
        }
        .padding(.leading, 8 + indent)
        .padding(.trailing, 4)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius - 2, style: .continuous)
                .fill(background)
                .shadow(color: .black.opacity(isSelected ? 0.08 : 0), radius: 1.5, y: 0.5)
        )
        .overlay(alignment: .leading) {
            // Private tabs keep a colored edge so they read as private even in a long list.
            if let tint = Theme.tint(for: tab.kind), isSelected {
                Capsule().fill(tint).frame(width: 3, height: 14).padding(.leading, 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius - 2, style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .contextMenu { TabContextMenu(tab: tab, state: state) }
        .draggable(tab.id.uuidString) {
            Label(tab.displayTitle, systemImage: "doc")
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(.regularMaterial))
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            let folder = state.visibleFolders.first { $0.id == tab.folderID }
            withAnimation(.easeOut(duration: 0.15)) { state.moveTab(withID: id, before: tab, into: folder) }
            return true
        } isTargeted: { isDropTarget = $0 }
        .overlay(alignment: .top) {
            if isDropTarget {
                Capsule().fill(Theme.accent).frame(height: 2).offset(y: -1).allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Shows this tab beside the open one, or ends the split it is part of.
    private var splitButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) {
                if isInSplit { state.endSplitView() } else { state.showInSplit(tab) }
            }
        } label: {
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 18, height: 18)
        }
        .buttonStyle(ChromeButtonStyle(isActive: isInSplit))
        .frame(width: 20, height: 20)
        .help(isInSplit
              ? String(localized: "Geteilte Ansicht beenden")
              : String(localized: "Neben dem offenen Tab anzeigen"))
        .accessibilityLabel(isInSplit
              ? String(localized: "Geteilte Ansicht beenden")
              : String(localized: "Neben dem offenen Tab anzeigen"))
    }

    private var background: Color {
        if isSelected { return Theme.raisedFill }
        return isHovering ? Theme.hoverFill : .clear
    }

    @ViewBuilder
    private var icon: some View {
        if tab.isLoading && tab.favicon == nil {
            ProgressView()
                .controlSize(.mini)
                .tint(tab.kind.isTor ? Theme.tor : nil)
        } else if let favicon = tab.favicon {
            Image(nsImage: favicon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        } else if tab.kind.isIncognito {
            Image(systemName: "eye.slash.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.incognito)
        } else if tab.kind.isTor {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 13))
                .foregroundStyle(Theme.tor)
        } else if tab.isBlank {
            Image(systemName: "square.on.square.dashed")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiaryLabel)
        } else {
            Image(systemName: "globe")
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryLabel)
        }
    }
}

/// Right-click menu of a tab: reload, favorites, split view, folders, workspaces, close.
private struct TabContextMenu: View {
    let tab: BrowserTab
    let state: BrowserState

    var body: some View {
        Button("Neu laden") { tab.reload() }
        if state.canSleep(tab) {
            Button("Jetzt schlafen legen") { state.sleepNow(tab) }
        }
        if tab.kind.allowsPersistence, tab.url != nil {
            if Favorites.shared.contains(host: tab.url?.host()) {
                Button("Aus Favoriten entfernen") { Favorites.shared.remove(host: tab.url?.host()) }
            } else {
                Button("Als Favorit anheften") { Favorites.shared.add(tab) }
                    .disabled(Favorites.shared.isFull)
            }
        }
        Divider()
        if state.isInSplit(tab) {
            Button("Geteilte Ansicht beenden") { state.endSplitView() }
        } else if tab.id != state.selectedTabID {
            Button("Neben aktuellem Tab anzeigen") { state.showInSplit(tab) }
        }
        Menu("In Ordner") {
            Button("Neuer Ordner") { state.newFolder(with: tab) }
            let others = state.visibleFolders.filter { $0.id != tab.folderID }
            if !others.isEmpty { Divider() }
            ForEach(others) { folder in
                Button(folder.name) { state.move(tab, toFolder: folder) }
            }
            if tab.folderID != nil {
                Divider()
                Button("Aus Ordner nehmen") { state.move(tab, toFolder: nil) }
            }
        }
        let workspaces = Workspaces.shared.items
        if workspaces.count > 1 {
            Menu("In Arbeitsbereich") {
                ForEach(workspaces) { workspace in
                    Button {
                        state.move(tab, toWorkspace: workspace.id)
                    } label: {
                        Label(workspace.name, systemImage: workspace.symbol)
                    }
                    .disabled(workspace.id == state.currentWorkspace.id)
                }
            }
        }
        Divider()
        Button("Tab schließen") { state.close(tab) }
    }
}

/// Small purple capsule marking Tor content.
struct TorTag: View {
    var body: some View {
        Text("Tor")
            .font(Theme.font(10, weight: .semibold))
            .foregroundStyle(Theme.tor)
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(Capsule().fill(Theme.torFill))
    }
}
