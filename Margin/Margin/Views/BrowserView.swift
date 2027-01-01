import SwiftUI
import WebKit

/// Root view of a browser window.
///
/// ┌──────────┬─────────────────────────────────┬────────┐
/// │ sidebar  │ top bar (nav · address · blocker)│        │
/// │ (tabs)   ├─────────────────────────────────┤ margin │
/// │          │ web content                     │ ad slot│
/// └──────────┴─────────────────────────────────┴────────┘
struct BrowserView: View {
    let contentBlocker: ContentBlocker
    let torService: any TorService
    let downloadManager: DownloadManager

    @State private var state: BrowserState?
    /// Links that arrived before the window was ready (Margin was started by a link).
    @State private var pendingLinks: [URL] = []

    var body: some View {
        Group {
            if let state {
                BrowserLayout(state: state)
            } else {
                Theme.background
            }
        }
        .onAppear {
            if state == nil {
                state = BrowserState(
                    contentBlocker: contentBlocker,
                    torService: torService,
                    downloadManager: downloadManager
                )
                pendingLinks.forEach { state?.openExternal($0) }
                pendingLinks = []
            }
        }
        // Links from other apps open in this window instead of a new one.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onOpenURL { url in
            if let state { state.openExternal(url) } else { pendingLinks.append(url) }
        }
    }
}

private struct BrowserLayout: View {
    let state: BrowserState

    // Compact mode: which bars slid in, and the pending hide.
    @State private var isSidebarRevealed = false
    @State private var isTopBarRevealed = false
    @State private var isOverlayHovered = false
    @State private var hideTask: Task<Void, Never>?

    private var showsInlineSidebar: Bool { state.isSidebarVisible && !state.isCompact }

    var body: some View {
        let kindTint = state.selectedTab.flatMap { Theme.tint(for: $0.kind) }
        ZStack(alignment: .topLeading) {
            // Under the first-run questions the browser neither takes typing nor speaks.
            HStack(spacing: 0) {
                if showsInlineSidebar {
                    SidebarView(state: state)
                        .frame(width: Theme.sidebarWidth)
                        .transition(.move(edge: .leading))
                }

                VStack(spacing: 0) {
                    if !state.isCompact {
                        TopBarView(state: state)
                    }
                    HStack(spacing: Theme.cardInset) {
                        content
                            .animation(.easeOut(duration: 0.18), value: state.showsSettings)
                            .overlay {
                                if let glance = state.glanceTab {
                                    GlanceView(tab: glance, state: state)
                                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                                }
                            }
                            .animation(.spring(duration: 0.3), value: state.glanceTab?.id)
                            .overlay(alignment: .bottom) {
                                if let notice = state.notice {
                                    NoticeView(notice: notice, state: state)
                                        .padding(.bottom, 18)
                                        .transition(.move(edge: .bottom).combined(with: .opacity))
                                }
                            }
                            .animation(.spring(duration: 0.35), value: state.notice)
                        if state.showsAdSlot {
                            AdSlotView()
                                .frame(width: Theme.adSlotWidth)
                                .card(kind: .standard)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .padding(.leading, showsInlineSidebar ? 0 : Theme.cardInset)
                    .padding(.top, state.isCompact ? Theme.cardInset : 0)
                    .padding([.trailing, .bottom], Theme.cardInset)
                    .animation(.easeOut(duration: 0.2), value: state.showsAdSlot)
                }
            }

            .disabled(state.showsWelcome)
            .accessibilityHidden(state.showsWelcome)

            if state.isCompact, !state.showsWelcome {
                compactOverlay
            }

            if let purpose = state.areaPurpose {
                AreaSelectionView(purpose: purpose, state: state)
            }

            if state.showsWelcome {
                WelcomeView { withAnimation(.easeOut(duration: 0.3)) { state.finishWelcome() } }
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: state.isSidebarVisible)
        .sheet(isPresented: Bindable(MarginAds.shared).showsTopicSheet) { TopicChoiceSheet() }
        .animation(.easeOut(duration: 0.25), value: state.isCompact)
        // One continuous frame around the page: near-black in dark mode, translucent in light.
        // A wash of the workspace color sits on top, purple while a Tor tab is in front. The
        // default Pilcr-orange workspace keeps the frame neutral: orange is for accents only.
        .background(WindowTint(color: kindTint ?? state.currentWorkspace.frameTint))
        .background(FrameBackground())
        .ignoresSafeArea()
        .background(WindowAccessor { window in
            state.window = window
            updateTrafficLights()
        })
        .focusedSceneValue(\.browserState, state)
        .onChange(of: state.selectedTab?.displayTitle) { _, title in
            state.window?.title = title ?? "Margin"
        }
        .onChange(of: state.isCompact) { _, _ in
            isSidebarRevealed = false
            isTopBarRevealed = false
            updateTrafficLights()
        }
        .onChange(of: isSidebarRevealed) { _, _ in updateTrafficLights() }
        .onChange(of: state.addressFocusRequest) { _, _ in
            if state.isCompact { reveal(top: true) }
        }
        .onChange(of: state.selectedTab?.url) { _, _ in
            // Opening a page from the address field brings the page back in front.
            state.showsSettings = false
            if state.isCompact { scheduleHide() }
        }
    }

    /// The selected page, or both pages of a split.
    @ViewBuilder
    private var pages: some View {
        if let pair = state.splitPair {
            HStack(spacing: Theme.cardInset) {
                ForEach([pair.left, pair.right]) { tab in
                    TabContentView(tab: tab, state: state)
                        .card(kind: tab.kind, isActive: tab.id == state.selectedTabID)
                }
            }
        } else {
            TabContentView(tab: state.selectedTab, state: state)
                .card(kind: state.selectedTab?.kind ?? .standard)
        }
    }

    /// The page, or the settings in its place.
    @ViewBuilder
    private var content: some View {
        if state.showsSettings {
            SettingsView(state: state)
                .card(kind: .standard)
                .transition(.opacity.combined(with: .scale(scale: 0.99)))
        } else {
            pages
                .overlay(alignment: .top) {
                    if let tab = state.selectedTab, tab.isPickingElement {
                        PickerBar(tab: tab)
                            .padding(.top, 12)
                            .padding(.horizontal, 16)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(.spring(duration: 0.3), value: state.selectedTab?.isPickingElement)
        }
    }

    // MARK: Compact mode

    private var compactOverlay: some View {
        ZStack(alignment: .topLeading) {
            // Hot edges: touching them slides the bars in.
            HStack(spacing: 0) {
                Color.clear.frame(width: 6).contentShape(Rectangle())
                    .onHover { if $0 { reveal(sidebar: true) } }
                Spacer(minLength: 0)
            }
            VStack(spacing: 0) {
                Color.clear.frame(height: 6).contentShape(Rectangle())
                    .onHover { if $0 { reveal(top: true) } }
                Spacer(minLength: 0)
            }

            if isTopBarRevealed {
                TopBarView(state: state)
                    .floatingPanel()
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                    .padding(.leading, isSidebarRevealed ? Theme.sidebarWidth + 12 : 6)
                    .onHover(perform: overlayHover)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if isSidebarRevealed {
                SidebarView(state: state)
                    .frame(width: Theme.sidebarWidth)
                    .floatingPanel()
                    .padding(6)
                    .onHover(perform: overlayHover)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.28), value: isSidebarRevealed)
        .animation(.spring(duration: 0.28), value: isTopBarRevealed)
    }

    private func reveal(sidebar: Bool = false, top: Bool = false) {
        hideTask?.cancel()
        if sidebar { isSidebarRevealed = true }
        if top { isTopBarRevealed = true }
    }

    private func overlayHover(_ hovering: Bool) {
        isOverlayHovered = hovering
        if hovering { hideTask?.cancel() } else { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, !isOverlayHovered else { return }
            isSidebarRevealed = false
            isTopBarRevealed = false
        }
    }

    /// Compact mode hides the traffic lights until the sidebar slides in.
    private func updateTrafficLights() {
        let hidden = state.isCompact && !isSidebarRevealed
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            state.window?.standardWindowButton(type)?.isHidden = hidden
        }
    }
}

/// ⌥-click preview: the linked page in a floating card over the current one.
private struct GlanceView: View {
    let tab: BrowserTab
    let state: BrowserState

    var body: some View {
        ZStack {
            Color.black.opacity(0.22)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .onTapGesture { state.closeGlance() }

            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        if tab.isLoading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "eye")
                                .font(.system(size: 11, weight: .medium))
                        }
                        Text(tab.url?.host() ?? tab.displayTitle)
                            .font(Theme.font(12, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule().fill(.regularMaterial))

                    Spacer()

                    Button {
                        state.keepGlance()
                    } label: {
                        Label("Als Tab öffnen", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(Theme.font(12, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(Capsule().fill(.regularMaterial))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Vorschau als eigenen Tab behalten"))

                    Button {
                        state.closeGlance()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(.regularMaterial))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Vorschau schließen (Esc)"))
                    .accessibilityLabel(String(localized: "Vorschau schließen"))
                }

                TabContentView(tab: tab, state: state)
                    .card(kind: tab.kind)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                            .fill(Theme.page)
                            .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
                    )
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 20)
        }
    }
}

/// The window frame: Pilcr near-black in dark mode, the macOS sidebar material in light mode.
private struct FrameBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if colorScheme == .dark {
            Theme.darkFrame
        } else {
            VisualEffectBackground(material: .sidebar)
        }
    }
}

/// Soft diagonal wash of the workspace color over the window frame.
private struct WindowTint: View {
    let color: Color?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let color = color ?? .clear
        LinearGradient(
            colors: [color.opacity(colorScheme == .dark ? 0.12 : 0.10), color.opacity(0.02)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .animation(.easeInOut(duration: 0.35), value: color)
        .allowsHitTesting(false)
    }
}

private extension View {
    /// The page floats as a rounded card inside the window frame.
    /// `isActive`: the focused pane of a split view gets a colored edge.
    func card(kind: TabKind, isActive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        let tint = Theme.tint(for: kind)
        let stroke: Color = tint.map { $0.opacity(isActive ? 0.9 : 0.6) }
            ?? (isActive ? Theme.accent.opacity(0.7) : Theme.separator.opacity(0.6))
        // The shadow sits on a separate shape behind the page. Shadowing or masking the page
        // itself makes SwiftUI re-render it with every video frame, which flickers.
        // The web view rounds its own corners (`WebViewContainer`); native overlays clip
        // themselves (`cardClipped`).
        return self
            .background(shape.fill(Theme.page).shadow(color: .black.opacity(0.10), radius: 5, y: 1))
            .overlay(
                shape.strokeBorder(stroke, lineWidth: tint != nil || isActive ? 1.5 : 0.5)
                    .allowsHitTesting(false)
            )
    }

    /// Rounds native content drawn on a page card (start page, error page).
    func cardClipped() -> some View {
        clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    /// A bar floating over the page in compact mode.
    func floatingPanel() -> some View { marginFloatingPanel() }
}

extension View {
    /// Popover material, rounded, with a soft shadow: bars and notices floating over the page.
    func marginFloatingPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius + 2, style: .continuous)
        return self
            .background(VisualEffectBackground(material: .popover))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.separator.opacity(0.6), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 4)
    }
}

/// One tab's web view plus native overlays (start page, load error).
private struct TabContentView: View {
    let tab: BrowserTab?
    let state: BrowserState

    /// A Tor tab with a chosen exit country fails when no exit there is reachable; WebKit only
    /// reports a generic error, so say what actually happened.
    private func explained(_ error: BrowserTab.LoadError, in tab: BrowserTab) -> BrowserTab.LoadError {
        guard tab.kind.isTor, error.insecureFallback == nil,
              let endpoint = tab.torEndpoint, let country = endpoint.exitCountry,
              state.torService.connectionError(for: endpoint.isolationKey) != nil else { return error }
        return BrowserTab.LoadError(
            url: error.url,
            message: String(localized: "In \(TorExitCountry.name(for: country)) ist gerade kein Tor-Ausgang erreichbar. Wähle oben beim Tor-Symbol ein anderes Land oder Automatisch.")
        )
    }

    var body: some View {
        ZStack {
            if let tab {
                Group {
                    if tab.kind.isTor {
                        LetterboxedWebView(webView: tab.webView)
                    } else {
                        WebViewContainer(webView: tab.webView)
                    }
                }
                .pageTranslation(for: tab)

                if let editor = tab.pdfEditor {
                    PDFEditorView(editor: editor, state: state) { tab.closePDFEditor() }
                        .cardClipped()
                } else if tab.isBlank {
                    StartPageView(tab: tab, state: state).cardClipped()
                } else if let error = tab.loadError {
                    LoadErrorView(error: explained(error, in: tab), onRetry: { tab.reload() },
                                  onLoadInsecurely: { tab.loadInsecurely($0) })
                        .cardClipped()
                }

            }
        }
    }
}

/// Tor tabs show pages in a viewport rounded down to steps of 200 × 100 points, like Tor
/// Browser's letterboxing. Sites can read the viewport size; rounding puts many users into
/// the same few sizes instead of revealing the exact window size. The gap stays empty.
private struct LetterboxedWebView: View {
    let webView: WKWebView

    static let step = CGSize(width: 200, height: 100)

    var body: some View {
        GeometryReader { proxy in
            let size = Self.rounded(proxy.size)
            WebViewContainer(webView: webView)
                .frame(width: size.width, height: size.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    static func rounded(_ size: CGSize) -> CGSize {
        func round(_ value: CGFloat, _ step: CGFloat) -> CGFloat {
            value < step ? value : (value / step).rounded(.down) * step
        }
        return CGSize(width: round(size.width, step.width), height: round(size.height, step.height))
    }
}

/// Short confirmation at the bottom of the page, e.g. after a screenshot was saved.
private struct NoticeView: View {
    let notice: BrowserState.Notice
    let state: BrowserState

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.isError ? Theme.warning : Theme.success)
            Text(notice.text)
                .font(Theme.font(13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            if let url = notice.fileURL {
                if notice.isImage, let image = NSImage(contentsOf: url) {
                    Button("Kopieren") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([image])
                        state.dismissNotice()
                    }
                }
                Button("Im Finder zeigen") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    state.dismissNotice()
                }
            }
            if let settings = notice.settingsURL {
                Button("Einstellungen öffnen") {
                    NSWorkspace.shared.open(settings)
                    state.dismissNotice()
                }
            }
            Button { state.dismissNotice() } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.tertiaryLabel)
            .accessibilityLabel(String(localized: "Schließen"))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 40)
        .floatingPanel()
        .frame(maxWidth: 620)
    }
}
