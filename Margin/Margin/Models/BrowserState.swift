import AppKit
import Observation
import WebKit

/// State of one browser window: its tabs, the selection and window-level chrome toggles.
@Observable
final class BrowserState {
    private(set) var tabs: [BrowserTab] = []
    private(set) var selectedTabID: BrowserTab.ID? {
        // A tab coming to the front wakes up, and so does its split partner.
        didSet {
            if oldValue != selectedTabID {
                let previous = tabs.first { $0.id == oldValue }
                previous?.lastActive = Date()
                // Optional: a playing video follows the user into a floating window.
                if MediaPreferences.autoPictureInPicture, let previous,
                   previous.isPlayingMedia, previous.hasVideo, !previous.isInPictureInPicture,
                   !(splitPair.map { $0.left === previous || $0.right === previous } ?? false) {
                    float(previous, leaving: true)
                }
                // Back on the tab: the video returns into the page.
                if MediaPreferences.autoPictureInPicture, let selectedTab, selectedTab.isInPictureInPicture {
                    returnFromPictureInPicture(selectedTab)
                }
                showsSettings = false
                selectedTab?.stopPickingElement()
                previous?.stopPickingElement()
            }
            selectedTab?.wake()
            if let pair = splitPair { pair.left.wake(); pair.right.wake() }
        }
    }
    /// Settings shown in place of the page, inside the window.
    var showsSettings = false

    private static let welcomeDoneKey = "Welcome.done"
    /// The first-run questions, in place of the browser. Only the first window shows them.
    var showsWelcome = false
    private static var hasOfferedWelcome = false

    func finishWelcome() {
        UserDefaults.standard.set(true, forKey: Self.welcomeDoneKey)
        showsWelcome = false
    }

    /// ⌘, with no window open: the next window starts with the settings.
    static var opensSettingsOnLaunch = false

    /// The tab whose media the sidebar offers controls for: the one playing, else the one
    /// that played last. Not the tab in front unless its video floats.
    var mediaTab: BrowserTab? {
        let candidates = tabs.filter { $0.hasMedia && ($0.id != selectedTabID || $0.isInPictureInPicture) }
        return candidates.first(where: \.isPlayingMedia)
            ?? candidates.max { $0.mediaLastPlayed < $1.mediaLastPlayed }
    }

    /// Floats a tab's video, or brings it back into its tab (switching there first).
    func togglePictureInPicture(_ tab: BrowserTab) {
        if tab.isInPictureInPicture {
            if tab.id != selectedTabID { select(tab) }
            returnFromPictureInPicture(tab)
        } else {
            float(tab)
        }
    }

    /// WebKit only floats a video whose page is in a window. A page in the background is parked
    /// in the window, nearly transparent and behind everything, until the floating window is up.
    private func float(_ tab: BrowserTab, leaving: Bool = false) {
        let webView = tab.webView
        let parking = window?.contentView
        // A tab just switched away from is still in the window, but not for long.
        let parked = (leaving || webView.window == nil) && parking != nil
        if parked, let parking {
            webView.removeFromSuperview()
            webView.frame = NSRect(x: 0, y: 0, width: 480, height: 270)
            webView.autoresizingMask = []
            webView.alphaValue = 0.01
            parking.addSubview(webView, positioned: .below, relativeTo: nil)
        }
        Task { @MainActor [weak tab, weak webView, weak parking] in
            tab?.setPictureInPicture(true)
            guard parked else { return }
            try? await Task.sleep(for: .seconds(2))
            webView?.alphaValue = 1
            // Unless the tab came back to the front meanwhile, it leaves the window again.
            if let webView, let parking, webView.superview === parking { webView.removeFromSuperview() }
        }
    }

    private func returnFromPictureInPicture(_ tab: BrowserTab) {
        Task { @MainActor [weak tab] in
            // Give the web view a moment to be back in the window.
            try? await Task.sleep(for: .milliseconds(250))
            tab?.setPictureInPicture(false)
        }
    }

    /// Incremented to ask the address bar to take focus (⌘L, new tab).
    private(set) var addressFocusRequest = 0
    /// Set with every focus request; an address bar that appears later (compact mode slides
    /// it in) picks it up on appear.
    var isAddressFocusPending = false

    /// User preference for Margin's ad surface. Tor tabs never show it, see `showsAdSlot`.
    var isAdSlotEnabled: Bool {
        didSet { UserDefaults.standard.set(isAdSlotEnabled, forKey: Self.adSlotKey) }
    }

    var isSidebarVisible: Bool {
        didSet { UserDefaults.standard.set(isSidebarVisible, forKey: Self.sidebarKey) }
    }

    /// Compact mode: sidebar and top bar hide and slide in when the pointer reaches the edge.
    var isCompact: Bool {
        didSet { UserDefaults.standard.set(isCompact, forKey: Self.compactKey) }
    }

    // MARK: Workspaces, folders, split view, glance

    private(set) var currentWorkspaceID: UUID
    /// The tab last selected in each workspace, restored when switching back.
    @ObservationIgnored private var lastSelection: [UUID: BrowserTab.ID] = [:]

    private(set) var folders: [TabFolder] = []

    /// Two tabs shown side by side. Visible while one of them is selected.
    private(set) var splitTabIDs: (left: BrowserTab.ID, right: BrowserTab.ID)?

    /// Link preview floating over the page (⌥-click). Not in `tabs` until kept.
    private(set) var glanceTab: BrowserTab?

    /// A short message at the bottom of the window, e.g. "Bildschirmfoto gesichert".
    struct Notice: Equatable {
        var id = UUID()
        let text: String
        var fileURL: URL?
        var isImage = false
        /// Opens System Settings at the right place, e.g. the screen recording permission.
        var settingsURL: URL?
        var isError = false
    }

    /// Set while the user drags out an area of the page to capture.
    var areaPurpose: AreaPurpose?

    private(set) var notice: Notice?

    func showNotice(_ notice: Notice) {
        self.notice = notice
        let id = notice.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if self?.notice?.id == id { self?.notice = nil }
        }
    }

    func dismissNotice() { notice = nil }

    @ObservationIgnored private var eventMonitor: Any?
    @ObservationIgnored private var sleepTimer: Timer?

    /// Minutes after which unused tabs sleep; 0 means never.
    static let sleepAfterKey = "Tabs.sleepAfterMinutes"
    static var sleepAfterMinutes: Int {
        UserDefaults.standard.object(forKey: sleepAfterKey) as? Int ?? 30
    }

    @ObservationIgnored let contentBlocker: ContentBlocker
    @ObservationIgnored let torService: any TorService
    @ObservationIgnored let downloadManager: DownloadManager
    @ObservationIgnored weak var window: NSWindow?

    private static let adSlotKey = "Browser.adSlotEnabled"
    private static let sidebarKey = "Browser.sidebarVisible"
    private static let compactKey = "Browser.compact"

    init(contentBlocker: ContentBlocker, torService: any TorService, downloadManager: DownloadManager) {
        self.contentBlocker = contentBlocker
        self.torService = torService
        self.downloadManager = downloadManager
        self.isAdSlotEnabled = UserDefaults.standard.object(forKey: Self.adSlotKey) as? Bool ?? true
        self.isSidebarVisible = UserDefaults.standard.object(forKey: Self.sidebarKey) as? Bool ?? true
        self.isCompact = UserDefaults.standard.bool(forKey: Self.compactKey)
        self.currentWorkspaceID = Workspaces.shared.first.id
        newTab()
        if !Self.hasOfferedWelcome, !UserDefaults.standard.bool(forKey: Self.welcomeDoneKey) {
            Self.hasOfferedWelcome = true
            showsWelcome = true
        }
        if Self.opensSettingsOnLaunch {
            Self.opensSettingsOnLaunch = false
            showsSettings = true
        }
        installEventMonitor()
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.putIdleTabsToSleep() }
        }
    }

    deinit {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        sleepTimer?.invalidate()
    }

    var selectedTab: BrowserTab? {
        tabs.first { $0.id == selectedTabID }
    }

    var currentWorkspace: Workspaces.Item {
        Workspaces.shared.item(currentWorkspaceID) ?? Workspaces.shared.first
    }

    /// Tabs of the current workspace.
    var visibleTabs: [BrowserTab] {
        let current = currentWorkspace.id
        return tabs.filter { Workspaces.shared.resolve($0.workspaceID) == current }
    }

    var visibleFolders: [TabFolder] {
        folders.filter { $0.workspaceID == currentWorkspace.id }
    }

    func tabs(in folder: TabFolder) -> [BrowserTab] {
        visibleTabs.filter { $0.folderID == folder.id }
    }

    /// Tabs of the current workspace that are in no folder.
    var looseTabs: [BrowserTab] {
        let folderIDs = Set(visibleFolders.map(\.id))
        return visibleTabs.filter { $0.folderID.map { !folderIDs.contains($0) } ?? true }
    }

    /// Sidebar order: folders first, then loose tabs. Used for ⇧⌘[ and ⇧⌘].
    private var sidebarOrder: [BrowserTab] {
        visibleFolders.flatMap { tabs(in: $0) } + looseTabs
    }

    var showsAdSlot: Bool {
        isAdSlotEnabled && MarginAds.shared.placement.includesSidebar
            && (selectedTab?.kind.allowsMarginAds ?? true)
            && (splitPair?.right.kind.allowsMarginAds ?? true)
    }

    /// True when this build contains Tor. Opening a Tor tab starts Tor first if needed.
    var canOpenTorTab: Bool {
        torService.status != .unavailable
    }

    @ObservationIgnored private var isWaitingForTor = false

    // MARK: Tabs

    /// `opener`: a Tor tab opened from another one exits in the same country.
    @discardableResult
    func newTab(
        url: URL? = nil, kind: TabKind = .standard, select: Bool = true, opener: BrowserTab? = nil
    ) -> BrowserTab? {
        let exitCountry = opener.map { $0.torEndpoint?.exitCountry } ?? TorExitCountry.preferred
        guard let tab = BrowserTab(
            kind: kind,
            contentBlocker: contentBlocker,
            torProxy: kind.isTor ? torService.endpointForNewTab(exitCountry: exitCountry) : nil
        ) else { return nil }
        insert(tab)

        if let url { tab.load(url) }
        if select {
            selectedTabID = tab.id
            // An empty tab shows the start page, whose search field takes the keyboard.
        }
        return tab
    }

    /// Adds a tab right after the selected one.
    private func insert(_ tab: BrowserTab) {
        tab.delegate = self
        tab.workspaceID = currentWorkspaceID
        // A tab opened from a tab in a folder joins that folder.
        if tab.folderID == nil, let folder = selectedTab?.folderID { tab.folderID = folder }
        let insertIndex = selectedTab.flatMap { current in tabs.firstIndex { $0 === current } }
            .map { $0 + 1 } ?? tabs.endIndex
        tabs.insert(tab, at: insertIndex)
    }

    func openIncognitoTab() {
        newTab(kind: .incognito)
    }

    /// Opens a private Tor tab, starting Tor first. If Tor fails, no tab opens (fail closed);
    /// the sidebar shows the error.
    func openTorTab() {
        guard canOpenTorTab else { return }
        if torService.status.socksPort != nil {
            newTab(kind: .tor)
            return
        }
        guard !isWaitingForTor else { return }
        isWaitingForTor = true
        Task {
            defer { isWaitingForTor = false }
            do {
                try await torService.start()
                newTab(kind: .tor)
            } catch {
                // Status carries the reason; nothing else to do here.
            }
        }
    }

    /// Moves a Tor tab to another exit country, like switching a VPN location. The tab is
    /// replaced by a fresh one (new data store, new circuits) that reloads the same address,
    /// so no open connection keeps using the old exit. Also becomes the default for new tabs.
    func changeExitCountry(of tab: BrowserTab, to country: String?) {
        TorExitCountry.preferred = country
        guard tab.kind.isTor, tab.torEndpoint?.exitCountry != country,
              let index = tabs.firstIndex(where: { $0 === tab }),
              let replacement = BrowserTab(
                  kind: .tor,
                  contentBlocker: contentBlocker,
                  torProxy: torService.endpointForNewTab(exitCountry: country)
              ) else { return }
        replacement.delegate = self
        let url = tab.url
        tab.tearDown()
        tabs[index] = replacement
        if selectedTabID == tab.id { selectedTabID = replacement.id }
        if let url { replacement.load(url) }
    }

    func select(_ tab: BrowserTab) {
        if Workspaces.shared.resolve(tab.workspaceID) != currentWorkspace.id {
            currentWorkspaceID = Workspaces.shared.resolve(tab.workspaceID)
        }
        selectedTabID = tab.id
    }

    /// Opens a pinned site: jumps to a normal tab already showing it, else loads it in the
    /// current empty tab, else opens a new tab.
    func open(_ favorite: Favorites.Item) {
        if let open = tabs.first(where: { $0.kind == .standard && $0.url?.host()?.lowercased() == favorite.host }) {
            select(open)
        } else if let current = selectedTab, current.kind == .standard, current.isBlank {
            current.load(favorite.url)
        } else {
            newTab(url: favorite.url)
        }
    }

    /// Opens a link or file another app handed to Margin, in a normal tab.
    func openExternal(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "file"].contains(scheme) else { return }
        showsSettings = false
        if let current = selectedTab, current.kind == .standard, current.isBlank {
            current.load(url)
        } else {
            newTab(url: url)
        }
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        let order = sidebarOrder
        let orderIndex = order.firstIndex { $0 === tab } ?? 0
        tab.tearDown()
        tabs.remove(at: index)
        if let split = splitTabIDs, split.left == tab.id || split.right == tab.id {
            splitTabIDs = nil
        }
        pruneFolders()

        if tabs.isEmpty {
            selectedTabID = nil
            window?.performClose(nil)
            return
        }
        guard selectedTabID == tab.id else { return }
        let remaining = sidebarOrder
        if remaining.isEmpty {
            // Last tab of this workspace: keep the workspace with an empty tab.
            newTab()
        } else if let opener = tab.opener, remaining.contains(where: { $0 === opener }) {
            // A closed pop-up returns to the page that opened it.
            selectedTabID = opener.id
        } else {
            selectedTabID = remaining[min(orderIndex, remaining.count - 1)].id
        }
    }

    func closeSelectedTab() {
        if let selectedTab { close(selectedTab) }
    }

    func selectAdjacentTab(offset: Int) {
        let order = sidebarOrder
        guard !order.isEmpty, let current = selectedTab,
              let index = order.firstIndex(where: { $0 === current }) else { return }
        let next = (index + offset + order.count) % order.count
        selectedTabID = order[next].id
    }

    // MARK: Workspaces

    func switchWorkspace(to id: UUID) {
        guard id != currentWorkspace.id, Workspaces.shared.item(id) != nil else { return }
        if let selectedTabID { lastSelection[currentWorkspace.id] = selectedTabID }
        closeGlance()
        currentWorkspaceID = id
        let order = sidebarOrder
        if let remembered = lastSelection[id], order.contains(where: { $0.id == remembered }) {
            selectedTabID = remembered
        } else if let first = order.first {
            selectedTabID = first.id
        } else {
            newTab()
        }
    }

    func switchWorkspace(offset: Int) {
        let items = Workspaces.shared.items
        guard items.count > 1, let index = items.firstIndex(where: { $0.id == currentWorkspace.id }) else { return }
        switchWorkspace(to: items[(index + offset + items.count) % items.count].id)
    }

    func addWorkspace() -> Workspaces.Item {
        let item = Workspaces.shared.add()
        switchWorkspace(to: item.id)
        return item
    }

    /// Deletes a workspace; its tabs in this window move to the first remaining one.
    func deleteWorkspace(_ id: UUID) {
        guard Workspaces.shared.items.count > 1 else { return }
        let wasCurrent = id == currentWorkspace.id
        Workspaces.shared.remove(id)
        let fallback = Workspaces.shared.first.id
        for tab in tabs where tab.workspaceID == id { tab.workspaceID = fallback }
        for index in folders.indices where folders[index].workspaceID == id {
            folders[index].workspaceID = fallback
        }
        pruneFolders()
        if wasCurrent {
            currentWorkspaceID = fallback
            if let first = sidebarOrder.first { selectedTabID = first.id } else { newTab() }
        }
    }

    func move(_ tab: BrowserTab, toWorkspace id: UUID) {
        guard Workspaces.shared.resolve(tab.workspaceID) != id else { return }
        let wasSelected = tab.id == selectedTabID
        let orderIndex = sidebarOrder.firstIndex { $0 === tab } ?? 0
        tab.workspaceID = id
        tab.folderID = nil
        if let split = splitTabIDs, split.left == tab.id || split.right == tab.id { splitTabIDs = nil }
        pruneFolders()
        guard wasSelected else { return }
        let remaining = sidebarOrder
        if remaining.isEmpty { newTab() } else { selectedTabID = remaining[min(orderIndex, remaining.count - 1)].id }
    }

    // MARK: Folders

    @discardableResult
    func newFolder(with tab: BrowserTab) -> TabFolder {
        let count = visibleFolders.count + 1
        let folder = TabFolder(name: String(localized: "Ordner \(count)"), workspaceID: currentWorkspace.id)
        folders.append(folder)
        tab.folderID = folder.id
        pruneFolders()
        return folder
    }

    func move(_ tab: BrowserTab, toFolder folder: TabFolder?) {
        tab.folderID = folder?.id
        if let folder, let index = folders.firstIndex(of: folder) { folders[index].isExpanded = true }
        pruneFolders()
    }

    func toggle(_ folder: TabFolder) {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].isExpanded.toggle()
    }

    func rename(_ folder: TabFolder, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].name = trimmed
    }

    /// Removes the folder but keeps its tabs.
    func dissolve(_ folder: TabFolder) {
        for tab in tabs where tab.folderID == folder.id { tab.folderID = nil }
        folders.removeAll { $0.id == folder.id }
    }

    func closeTabs(in folder: TabFolder) {
        for tab in tabs(in: folder) { close(tab) }
        folders.removeAll { $0.id == folder.id }
    }

    /// Folders stay until the user removes them, even when empty; only a folder whose
    /// workspace is gone moves to the first workspace.
    private func pruneFolders() {
        for index in folders.indices where Workspaces.shared.item(folders[index].workspaceID) == nil {
            folders[index].workspaceID = Workspaces.shared.first.id
        }
    }

    /// An empty folder in the current workspace, ready to take tabs by drag and drop.
    @discardableResult
    func newEmptyFolder() -> TabFolder {
        let folder = TabFolder(name: String(localized: "Ordner \(visibleFolders.count + 1)"),
                               workspaceID: currentWorkspace.id)
        folders.append(folder)
        return folder
    }

    func delete(_ folder: TabFolder) {
        dissolve(folder)
    }

    /// Drag and drop in the sidebar: puts the dragged tab before `target` (or at the end) and
    /// into `folder` (nil: no folder).
    func moveTab(withID id: String, before target: BrowserTab?, into folder: TabFolder?) {
        guard let tab = tabs.first(where: { $0.id.uuidString == id }), tab !== target else { return }
        tabs.removeAll { $0 === tab }
        if let target, let index = tabs.firstIndex(where: { $0 === target }) {
            tabs.insert(tab, at: index)
        } else {
            tabs.append(tab)
        }
        tab.workspaceID = currentWorkspace.id
        tab.folderID = folder?.id
        if let folder, let index = folders.firstIndex(where: { $0.id == folder.id }) {
            folders[index].isExpanded = true
        }
    }

    // MARK: Sleeping tabs

    /// Puts tabs to sleep that were not in front for a while. Never the visible ones, a
    /// glance, or a tab playing sound or using camera or microphone.
    private func putIdleTabsToSleep() {
        let minutes = Self.sleepAfterMinutes
        guard minutes > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(minutes) * 60)
        let visible = Set([selectedTabID, splitTabIDs?.left, splitTabIDs?.right].compactMap { $0 })
        for tab in tabs where !tab.isAsleep && !visible.contains(tab.id) && tab.lastActive < cutoff && !tab.isBlank {
            tab.webView.requestMediaPlaybackState { [weak tab] state in
                guard let tab, state == .none,
                      tab.webView.cameraCaptureState == .none,
                      tab.webView.microphoneCaptureState == .none else { return }
                tab.sleep()
            }
        }
    }

    /// Whether a tab can be put to sleep by hand: a loaded page outside split view, and not
    /// the only tab left to show.
    func canSleep(_ tab: BrowserTab) -> Bool {
        !tab.isAsleep && !tab.isBlank && !isInSplit(tab)
            && (tab.id != selectedTabID || sidebarOrder.count > 1)
    }

    /// Puts a tab to sleep. The tab in front first hands over to its neighbour.
    func sleepNow(_ tab: BrowserTab) {
        guard canSleep(tab) else { return }
        if tab.id == selectedTabID {
            let order = sidebarOrder
            guard let index = order.firstIndex(where: { $0 === tab }) else { return }
            let neighbour = index > 0 ? order[index - 1] : order[index + 1]
            select(neighbour)
        }
        tab.sleep()
    }

    // MARK: Split view

    /// The pair to show, when the selected tab is part of it.
    var splitPair: (left: BrowserTab, right: BrowserTab)? {
        guard let ids = splitTabIDs, selectedTabID == ids.left || selectedTabID == ids.right,
              let left = tabs.first(where: { $0.id == ids.left }),
              let right = tabs.first(where: { $0.id == ids.right }) else { return nil }
        return (left, right)
    }

    func isInSplit(_ tab: BrowserTab) -> Bool {
        guard let ids = splitTabIDs else { return false }
        return ids.left == tab.id || ids.right == tab.id
    }

    /// Shows `tab` next to the selected tab.
    func showInSplit(_ tab: BrowserTab) {
        guard let current = selectedTab, current !== tab else { return }
        splitTabIDs = (current.id, tab.id)
        selectedTabID = tab.id
    }

    /// ⌥⌘S: splits the selected tab with a new empty tab, or ends the split.
    func toggleSplitView() {
        if let pair = splitPair {
            splitTabIDs = nil
            // A pane that was never used would only stay behind as an empty tab.
            if pair.right.isBlank, !pair.left.isBlank {
                select(pair.left)
                close(pair.right)
            }
            return
        }
        guard let current = selectedTab, let other = newTab(kind: current.kind, opener: current) else { return }
        splitTabIDs = (current.id, other.id)
    }

    func endSplitView() {
        splitTabIDs = nil
    }

    // MARK: Glance

    func keepGlance() {
        guard let tab = glanceTab else { return }
        glanceTab = nil
        insert(tab)
        selectedTabID = tab.id
    }

    func closeGlance() {
        glanceTab?.tearDown()
        glanceTab = nil
    }

    // MARK: Events

    /// Clicks pick the active pane in a split; Escape closes a glance.
    private func installEventMonitor() {
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.window === self.window, event.window != nil else { return event }
                if event.type == .keyDown {
                    if event.keyCode == 53, self.glanceTab != nil {
                        self.closeGlance()
                        return nil
                    }
                    return event
                }
                if self.glanceTab == nil, let pair = self.splitPair {
                    for tab in [pair.left, pair.right] where tab.webView.window != nil {
                        let point = tab.webView.convert(event.locationInWindow, from: nil)
                        if tab.webView.bounds.contains(point), tab.id != self.selectedTabID {
                            self.selectedTabID = tab.id
                        }
                    }
                }
                return event
            }
        }
    }

    // MARK: Address bar

    func focusAddressBar() {
        isAddressFocusPending = true
        addressFocusRequest += 1
    }

    func submitAddress(_ text: String) {
        guard let url = AddressResolver.resolve(text) else { return }
        if let selectedTab {
            selectedTab.load(url)
        } else {
            newTab(url: url)
        }
    }
}

extension BrowserState: BrowserTabDelegate {
    func tab(_ tab: BrowserTab, requestsNewTabWith url: URL, select: Bool) {
        // New tabs inherit the kind of their opener, so a Tor tab never spawns a clearnet tab.
        guard let newTab = newTab(kind: tab.kind, select: select, opener: tab) else { return }
        newTab.wasOpenedByPage = true
        newTab.load(url)
    }

    func tab(_ tab: BrowserTab, requestsPopupWith configuration: WKWebViewConfiguration) -> BrowserTab? {
        let popup = BrowserTab(kind: tab.kind, contentBlocker: contentBlocker, configuration: configuration)
        popup.wasOpenedByPage = true
        popup.opener = tab
        popup.torEndpoint = tab.torEndpoint
        insert(popup)
        selectedTabID = popup.id
        return popup
    }

    func tab(_ tab: BrowserTab, requestsGlanceWith url: URL) {
        closeGlance()
        let exitCountry = tab.torEndpoint?.exitCountry
        guard let preview = BrowserTab(
            kind: tab.kind,
            contentBlocker: contentBlocker,
            torProxy: tab.kind.isTor ? torService.endpointForNewTab(exitCountry: exitCountry) : nil
        ) else { return }
        preview.delegate = self
        preview.workspaceID = currentWorkspaceID
        preview.folderID = tab.folderID
        preview.wasOpenedByPage = true
        glanceTab = preview
        preview.load(url)
    }

    func tabRequestsClose(_ tab: BrowserTab) {
        if tab === glanceTab {
            closeGlance()
            return
        }
        // WebKit only lets scripts close windows they opened; keep the window alive.
        guard tab.wasOpenedByPage, tabs.count > 1 else { return }
        close(tab)
    }

    func tab(_ tab: BrowserTab, didStart download: WKDownload) {
        downloadManager.track(download, isPrivate: tab.kind.isPrivate)
        if tab === glanceTab, !tab.hasCommittedNavigation {
            closeGlance()
            return
        }
        // A tab a page opened only to start this download has nothing to show.
        if tab.wasOpenedByPage, !tab.hasCommittedNavigation, tabs.count > 1 {
            close(tab)
        }
    }
}
