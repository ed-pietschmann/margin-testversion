import SwiftUI

/// Left sidebar: favorites, the current workspace's folders and tabs, downloads, the
/// workspace switcher and the Tor / compact / ad surface controls.
struct SidebarView: View {
    let state: BrowserState

    @State private var renaming: RenameTarget?
    @State private var renameText = ""

    /// Folders with their tabs, then the loose tabs, in sidebar order.
    private var rows: [SidebarRow] {
        var rows: [SidebarRow] = []
        for folder in state.visibleFolders {
            let children = state.tabs(in: folder)
            rows.append(.folder(folder, count: children.count))
            guard folder.isExpanded else { continue }
            rows += children.map { .tab($0, inFolder: true) }
            if children.isEmpty { rows.append(.placeholder(folder.id)) }
        }
        rows += state.looseTabs.map { .tab($0, inFolder: false) }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Space for the traffic lights; doubles as a window drag handle.
            WindowDragArea()
                .frame(height: Theme.topBarHeight)

            FavoritesGridView(state: state)

            header

            ScrollView {
                LazyVStack(spacing: 2) {
                    // One flat list with row ids that change when a tab enters or leaves a
                    // folder. The same tab id in two ForEach blocks confuses LazyVStack: it
                    // kept showing a moved tab with its old indent and ignored collapsing.
                    ForEach(rows) { row in
                        switch row {
                        case .folder(let folder, let count):
                            FolderRow(folder: folder, count: count, state: state) {
                                startRenaming(.folder(folder))
                            }
                        case .tab(let tab, let indent):
                            TabRowView(tab: tab, state: state, indent: indent ? 14 : 0)
                        case .placeholder:
                            Text("Tabs hierher ziehen")
                                .font(Theme.font(12))
                                .foregroundStyle(Theme.tertiaryLabel)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 40)
                                .frame(height: 26)
                        }
                    }
                    NewTabRow(
                        onNewTab: { state.newTab() },
                        onNewFolder: { startRenaming(.folder(state.newEmptyFolder())) }
                    )
                    // Dropping here takes a tab out of its folder and puts it at the end.
                    .dropDestination(for: String.self) { ids, _ in
                        guard let id = ids.first else { return false }
                        withAnimation(.easeOut(duration: 0.15)) { state.moveTab(withID: id, before: nil, into: nil) }
                        return true
                    }
                }
                .padding(.horizontal, 10)
                .animation(.easeOut(duration: 0.15), value: state.visibleFolders)
            }
            .scrollIndicators(.never)

            Spacer(minLength: 0)
            DownloadsSectionView(manager: state.downloadManager)
                .animation(.easeOut(duration: 0.2), value: state.downloadManager.items.isEmpty)
            if let mediaTab = state.mediaTab {
                NowPlayingBar(tab: mediaTab, state: state)
            }
            WorkspaceSwitcher(state: state) { startRenaming(.workspace($0)) }
            footer
        }
        .animation(.spring(duration: 0.3), value: state.mediaTab?.id)
        .alert(renameTitle, isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("Name", text: $renameText)
            Button("Abbrechen", role: .cancel) { renaming = nil }
            Button("Umbenennen") { commitRename() }
        }
    }

    private var header: some View {
        let workspace = state.currentWorkspace
        return HStack(spacing: 6) {
            Image(systemName: workspace.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(workspace.color.color)
            SectionLabel(workspace.name)
            Spacer()
            Text("\(state.visibleTabs.count)")
                .font(Theme.font(11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.tertiaryLabel)
                .accessibilityLabel(String(localized: "\(state.visibleTabs.count) Tabs geöffnet"))
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { startRenaming(.workspace(workspace.id)) }
        .help(String(localized: "Doppelklick zum Umbenennen"))
    }

    private var footer: some View {
        HStack(spacing: 2) {
            // Both private kinds side by side as labeled capsules; a narrow sidebar drops the labels.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    TorButton(state: state)
                    IncognitoButton(state: state, showsLabel: true)
                }
                HStack(spacing: 4) {
                    TorButton(state: state)
                    IncognitoButton(state: state, showsLabel: false)
                }
            }
            Spacer(minLength: 0)
            Button {
                withAnimation(.easeOut(duration: 0.2)) { state.isCompact.toggle() }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(ChromeButtonStyle(isActive: state.isCompact))
            .accessibilityLabel(String(localized: "Kompaktmodus"))
            .help(String(localized: "Kompaktmodus (⌃⌘K): nur die Seite, Leisten erscheinen am Rand"))
            if MarginAds.shared.placement.includesSidebar {
                Button {
                    state.isAdSlotEnabled.toggle()
                } label: {
                    Image(systemName: "rectangle.righthalf.inset.filled")
                        .font(.system(size: 13))
                }
                .buttonStyle(ChromeButtonStyle(isActive: state.isAdSlotEnabled))
                .accessibilityLabel(state.isAdSlotEnabled
                      ? String(localized: "Margin-Fläche ausblenden")
                      : String(localized: "Margin-Fläche einblenden"))
                .help(state.isAdSlotEnabled
                      ? String(localized: "Margin-Fläche ausblenden")
                      : String(localized: "Margin-Fläche einblenden"))
            }
            Button { state.showsSettings.toggle() } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(ChromeButtonStyle(isActive: state.showsSettings))
            .accessibilityLabel(String(localized: "Einstellungen"))
            .help(String(localized: "Einstellungen (⌘,): Standardbrowser, Suche, Datenschutz, Tabs"))
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.separator).frame(height: 1).padding(.horizontal, 10)
        }
    }

    // MARK: Renaming

    enum RenameTarget {
        case workspace(UUID)
        case folder(TabFolder)
    }

    private var renameTitle: String {
        switch renaming {
        case .folder: String(localized: "Ordner umbenennen")
        default: String(localized: "Arbeitsbereich umbenennen")
        }
    }

    private func startRenaming(_ target: RenameTarget) {
        switch target {
        case .workspace(let id): renameText = Workspaces.shared.item(id)?.name ?? ""
        case .folder(let folder): renameText = folder.name
        }
        renaming = target
    }

    private func commitRename() {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { renaming = nil }
        guard !name.isEmpty, let renaming else { return }
        switch renaming {
        case .workspace(let id): Workspaces.shared.update(id) { $0.name = name }
        case .folder(let folder): state.rename(folder, to: name)
        }
    }
}

/// Header row of a tab folder: chevron, name, tab count. Click folds it.
private struct FolderRow: View {
    let folder: TabFolder
    let count: Int
    let state: BrowserState
    let onRename: () -> Void
    @State private var isHovering = false
    @State private var isDropTarget = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.tertiaryLabel)
                .rotationEffect(.degrees(folder.isExpanded ? 90 : 0))
                .frame(width: 10)
            Image(systemName: folder.isExpanded ? "folder" : "folder.fill")
                .font(.system(size: 12))
                .foregroundStyle(state.currentWorkspace.color.color)
            Text(folder.name)
                .font(Theme.font(13, weight: .medium))
                .foregroundStyle(Theme.label)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(count)")
                .font(Theme.font(11))
                .monospacedDigit()
                .foregroundStyle(Theme.tertiaryLabel)
                .padding(.trailing, 6)
        }
        .padding(.leading, 6)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius - 2, style: .continuous)
                .fill(isHovering ? Theme.hoverFill : .clear)
        )
        .contentShape(Rectangle())
        // A single click toggles at once; a double click toggles twice (no net change) and
        // renames. Waiting for a possible second click would make every toggle feel slow.
        .onTapGesture(perform: toggle)
        .simultaneousGesture(TapGesture(count: 2).onEnded(onRename))
        .onHover { isHovering = $0 }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            withAnimation(.easeOut(duration: 0.15)) { state.moveTab(withID: id, before: nil, into: folder) }
            return true
        } isTargeted: { isDropTarget = $0 }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius - 2, style: .continuous)
                .strokeBorder(isDropTarget ? Theme.accent : .clear, lineWidth: 1.5)
                .allowsHitTesting(false)
        )
        .contextMenu {
            Button("Umbenennen …", action: onRename)
            Button("Ordner entfernen, Tabs behalten") { state.dissolve(folder) }
            Divider()
            Button("Alle Tabs im Ordner schließen") { state.closeTabs(in: folder) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(folder.isExpanded ? String(localized: "geöffnet") : String(localized: "zugeklappt"))
        .accessibilityAction(.default, toggle)
        .accessibilityAction(named: Text("Umbenennen"), onRename)
    }

    private func toggle() {
        withAnimation(.easeOut(duration: 0.15)) { state.toggle(folder) }
    }
}

/// Zen-style workspace switcher: one symbol per workspace, the current one in its color.
private struct WorkspaceSwitcher: View {
    let state: BrowserState
    let onRename: (UUID) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Workspaces.shared.items) { workspace in
                let isCurrent = workspace.id == state.currentWorkspace.id
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { state.switchWorkspace(to: workspace.id) }
                } label: {
                    Image(systemName: isCurrent ? workspace.symbol + ".fill" : workspace.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(ChromeButtonStyle(isActive: isCurrent, tint: workspace.color.color))
                .help(workspace.name)
                .accessibilityLabel(workspace.name)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                .contextMenu {
                    Button("Umbenennen …") { onRename(workspace.id) }
                    Menu("Symbol") {
                        ForEach(Workspaces.symbols, id: \.self) { symbol in
                            Button {
                                Workspaces.shared.update(workspace.id) { $0.symbol = symbol }
                            } label: {
                                Label(symbol, systemImage: symbol)
                            }
                        }
                    }
                    Menu("Farbe") {
                        ForEach(WorkspaceColor.allCases) { color in
                            Button(color.name) {
                                Workspaces.shared.update(workspace.id) { $0.color = color }
                            }
                        }
                    }
                    Divider()
                    Button("Arbeitsbereich löschen") {
                        withAnimation(.easeOut(duration: 0.2)) { state.deleteWorkspace(workspace.id) }
                    }
                    .disabled(Workspaces.shared.items.count < 2)
                }
            }
            Button {
                let item = withAnimation(.easeOut(duration: 0.2)) { state.addWorkspace() }
                onRename(item.id)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(ChromeButtonStyle())
            .help(String(localized: "Neuer Arbeitsbereich"))
            .accessibilityLabel(String(localized: "Neuer Arbeitsbereich"))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

private struct NewTabRow: View {
    let onNewTab: () -> Void
    let onNewFolder: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 2) {
            newTabButton
            Button(action: onNewFolder) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(ChromeButtonStyle())
            .help(String(localized: "Neuer Ordner: Tabs per Ziehen hineinlegen"))
            .accessibilityLabel(String(localized: "Neuer Ordner"))
        }
    }

    private var newTabButton: some View {
        Button(action: onNewTab) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16)
                Text("Neuer Tab")
                    .font(Theme.font(13))
                Spacer()
                if isHovering { ShortcutHint("⌘T") }
            }
            .foregroundStyle(isHovering ? Theme.label : Theme.secondaryLabel)
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlRadius)
                    .fill(isHovering ? Theme.hoverFill : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.controlRadius))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// Opens an incognito tab; the graphite counterpart of the Tor button.
private struct IncognitoButton: View {
    let state: BrowserState
    let showsLabel: Bool
    @State private var isHovering = false

    var body: some View {
        Button {
            state.openIncognitoTab()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 12, weight: .medium))
                if showsLabel {
                    Text("Inkognito")
                        .font(Theme.font(12, weight: .medium))
                }
            }
            .foregroundStyle(Theme.incognito)
            .padding(.horizontal, showsLabel ? 9 : 8)
            .frame(height: 28)
            .background(Capsule().fill(isHovering ? Theme.incognitoFill : Theme.incognito.opacity(0.1)))
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(String(localized: "Inkognito-Tab (⇧⌘N): vergisst alles beim Schließen, ohne Tor"))
        .accessibilityLabel(String(localized: "Inkognito-Tab öffnen"))
    }
}

/// Opens a Tor tab and shows where Tor stands: not started, connecting, ready or failed.
private struct TorButton: View {
    let state: BrowserState
    @State private var isHovering = false

    var body: some View {
        let status = state.torService.status
        Button {
            state.openTorTab()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol(for: status))
                    .font(.system(size: 12, weight: .medium))
                    .symbolEffect(.pulse, isActive: isStarting(status))
                Text(label(for: status))
                    .font(Theme.font(12, weight: .medium))
            }
            .foregroundStyle(color(for: status))
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Capsule().fill(isHovering ? Theme.torFill : Theme.tor.opacity(0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .disabled(!state.canOpenTorTab || isStarting(status))
        .help(help(for: status))
        .accessibilityLabel(String(localized: "Tor-Tab öffnen"))
        .accessibilityValue(label(for: status))
    }

    private func isStarting(_ status: TorStatus) -> Bool {
        if case .starting = status { return true }
        return false
    }

    private func symbol(for status: TorStatus) -> String {
        if case .failed = status { return "exclamationmark.shield" }
        return "lock.shield"
    }

    private func label(for status: TorStatus) -> String {
        switch status {
        case .unavailable: String(localized: "Tor fehlt")
        case .stopped, .ready: String(localized: "Tor")
        case .starting(let progress):
            progress > 0
                ? String(localized: "Verbindet … \(Int(progress * 100)) %")
                : String(localized: "Verbindet …")
        case .failed: String(localized: "Tor-Fehler")
        }
    }

    private func color(for status: TorStatus) -> Color {
        switch status {
        case .unavailable: Theme.tertiaryLabel
        case .stopped, .starting, .ready: Theme.tor
        case .failed: Theme.warning
        }
    }

    private func help(for status: TorStatus) -> String {
        switch status {
        case .unavailable:
            String(localized: "Tor ist in diesem Build nicht enthalten.")
        case .stopped:
            String(localized: "Privaten Tor-Tab öffnen (⇧⌘T). Startet zuerst die Verbindung zum Tor-Netz.")
        case .starting:
            String(localized: "Verbindung zum Tor-Netz wird aufgebaut …")
        case .ready:
            String(localized: "Privaten Tor-Tab öffnen (⇧⌘T)")
        case .failed(let message):
            String(localized: "\(message) Klicken, um es erneut zu versuchen.")
        }
    }
}

/// One line of the sidebar's tab list.
private enum SidebarRow: Identifiable {
    case folder(TabFolder, count: Int)
    case tab(BrowserTab, inFolder: Bool)
    case placeholder(UUID)

    var id: String {
        switch self {
        case .folder(let folder, _): "folder-\(folder.id)"
        case .tab(let tab, let inFolder): (inFolder ? "nested-" : "tab-") + tab.id.uuidString
        case .placeholder(let folderID): "empty-\(folderID)"
        }
    }
}
