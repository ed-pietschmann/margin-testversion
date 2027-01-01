import AppKit
import SwiftUI
import Observation
import WebKit

/// Lets a tab hand work to its window: new tabs (target=_blank, ⌘-click) and downloads.
protocol BrowserTabDelegate: AnyObject {
    func tab(_ tab: BrowserTab, requestsNewTabWith url: URL, select: Bool)
    /// A page opened a window (login pop-up, target=_blank). The new tab must use exactly
    /// this configuration so the page keeps its `window.opener`.
    func tab(_ tab: BrowserTab, requestsPopupWith configuration: WKWebViewConfiguration) -> BrowserTab?
    /// The page called `window.close()`.
    func tabRequestsClose(_ tab: BrowserTab)
    func tab(_ tab: BrowserTab, didStart download: WKDownload)
    /// ⌥-click on a link: show it in a floating preview instead of navigating.
    func tab(_ tab: BrowserTab, requestsGlanceWith url: URL)
}

/// One tab with its own `WKWebView`. Mirrors the web view's state for SwiftUI.
@Observable
final class BrowserTab: NSObject, Identifiable {
    struct LoadError: Equatable {
        let url: URL?
        let message: String
        /// Set when a Tor tab's HTTPS upgrade failed: the plain-HTTP address the user may
        /// still choose to open.
        var insecureFallback: URL? = nil

        /// Margin's own wording for common network failures. System texts follow the
        /// framework's localization and may not match the app's language.
        static func message(for error: NSError) -> String {
            guard error.domain == NSURLErrorDomain else { return error.localizedDescription }
            switch error.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return String(localized: "Keine Internetverbindung.")
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return String(localized: "Diese Adresse gibt es nicht, oder der Name lässt sich gerade nicht auflösen.")
            case NSURLErrorCannotConnectToHost:
                return String(localized: "Der Server antwortet nicht.")
            case NSURLErrorTimedOut:
                return String(localized: "Der Server hat zu lange gebraucht.")
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected:
                return String(localized: "Keine sichere Verbindung möglich. Das Zertifikat der Seite ist ungültig.")
            case NSURLErrorAppTransportSecurityRequiresSecureConnection:
                return String(localized: "Die Seite bietet keine sichere Verbindung an.")
            case NSURLErrorBadURL, NSURLErrorUnsupportedURL:
                return String(localized: "Diese Adresse kann Margin nicht öffnen.")
            default:
                return error.localizedDescription
            }
        }
    }

    let id = UUID()
    let kind: TabKind
    /// Replaced by an empty web view while the tab sleeps, see `sleep()`.
    private(set) var webView: WKWebView

    private(set) var title = ""
    private(set) var url: URL?
    private(set) var favicon: NSImage?
    private(set) var isLoading = false
    private(set) var progress: Double = 0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var loadError: LoadError?

    /// Requests matched by the rule lists on the current page (estimate, see `BlockedCounterScript`).
    private(set) var blockedRequests = 0
    /// Elements hidden by `css-display-none` rules on the current page.
    private(set) var hiddenElements = 0
    private(set) var isBlockingPaused = false

    var blockedTotal: Int { blockedRequests + hiddenElements }

    /// A sleeping tab has released its page to free memory; it wakes when shown.
    private(set) var isAsleep = false
    @ObservationIgnored private var sleepingState: Any?
    @ObservationIgnored private var appearanceObserver: NSObjectProtocol?

    /// Whether the page can be, is being or was translated.
    var translation = TranslationStatus.none
    /// The page's language pack is not on this Mac yet; translating loads it once, for good.
    var translationNeedsDownload = false
    /// This page goes through the online translator (normal tabs, online switched on).
    var translatesOnline = false
    /// The page's language pack is on this Mac; the fallback when online translation fails.
    @ObservationIgnored var localPackInstalled = false
    /// What Margin recognised the page's language as, before any correction by the user.
    var detectedLanguage: String?
    /// The user picked the page's language by hand; online translation then names it.
    var translationSourceIsManual = false
    /// New text is being translated after the page changed; more changes wait for it.
    @ObservationIgnored var isTranslatingNewContent = false
    @ObservationIgnored var hasMoreNewContent = false
    /// The next local translation run covers only new text, not the whole page.
    @ObservationIgnored var nextLocalRunIsIncremental = false
    /// Bumped to ask the page view's translation host to run.
    var translationRequest = 0

    /// The main page is a PDF; it can be opened in Margin's PDF editor.
    private(set) var isPDF = false
    /// Open while the user edits this tab's PDF.
    var pdfEditor: PDFEditor?
    @ObservationIgnored var pdfFetcher: PDFFetcher?
    /// When the tab was last in front; long-unused tabs are put to sleep.
    @ObservationIgnored var lastActive = Date()

    // Page tools
    /// Zoom of the current page; remembered per site.
    private(set) var zoom: Double = 1
    /// "Element ausblenden" is on: clicks in the page hide elements instead of acting.
    private(set) var isPickingElement = false
    /// Elements the user hid on the current site.
    private(set) var userHiddenCount = 0
    /// Something played on this page since it loaded; the sidebar offers controls for it.
    private(set) var hasMedia = false
    private(set) var isPlayingMedia = false
    private(set) var hasVideo = false
    private(set) var isInPictureInPicture = false
    @ObservationIgnored private(set) var mediaLastPlayed = Date.distantPast
    @ObservationIgnored private var playingFrames: [String: Bool] = [:]
    @ObservationIgnored private var mediaFrame: WKFrameInfo?
    /// Private tabs keep zoom and hidden elements only while open.
    @ObservationIgnored private var sessionZoom: [String: Double] = [:]
    @ObservationIgnored private var sessionHidden: [String: [String]] = [:]
    @ObservationIgnored private var hiddenObserver: NSObjectProtocol?

    /// Title for the sidebar and window: page title, else host, else a placeholder.
    var displayTitle: String {
        if !title.isEmpty { return title }
        if let host = url?.host { return host }
        switch kind {
        case .tor: return String(localized: "Neuer Tor-Tab")
        case .incognito: return String(localized: "Neuer Inkognito-Tab")
        case .standard: return String(localized: "Neuer Tab")
        }
    }

    /// True while nothing has been loaded; the native start page is shown instead.
    var isBlank: Bool { url == nil && !isLoading && loadError == nil }

    /// Opened by a page (target=_blank, window.open) rather than by the user.
    @ObservationIgnored var wasOpenedByPage = false
    /// The tab whose page opened this one; selected again when this one closes itself.
    @ObservationIgnored weak var opener: BrowserTab?
    /// True once any page committed in this tab. A page-opened tab that only produced a
    /// download is closed again instead of lingering empty.
    @ObservationIgnored private(set) var hasCommittedNavigation = false

    /// Tor tabs: hosts the user allowed to load over plain HTTP in this tab.
    @ObservationIgnored private var insecureHosts: Set<String> = []
    /// Tor tabs: the HTTP address most recently upgraded to HTTPS, until a page commits.
    @ObservationIgnored private var pendingUpgrade: URL?
    /// Tor tabs: true when the current page was reached by upgrading HTTP to HTTPS.
    private(set) var wasUpgradedToHTTPS = false

    /// Workspace and sidebar folder this tab belongs to (window-local, not persisted).
    var workspaceID: UUID?
    var folderID: UUID?

    /// Tor tabs: proxy credentials and exit country. Pop-ups share their opener's.
    @ObservationIgnored var torEndpoint: TorProxyEndpoint?

    @ObservationIgnored weak var delegate: BrowserTabDelegate?
    @ObservationIgnored private let contentBlocker: ContentBlocker
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// Tor tabs keep site pauses in memory only.
    @ObservationIgnored private var sessionPausedHosts: Set<String> = []
    /// Changes on every committed navigation, so late counter results for the previous
    /// page are dropped.
    @ObservationIgnored private var pageToken = 0

    private var userContentController: WKUserContentController {
        webView.configuration.userContentController
    }

    /// Fails for a Tor tab when no Tor proxy is running.
    convenience init?(kind: TabKind, contentBlocker: ContentBlocker, torProxy: TorProxyEndpoint? = nil) {
        guard let configuration = WebViewFactory.makeConfiguration(kind: kind, torProxy: torProxy) else {
            return nil
        }
        self.init(kind: kind, contentBlocker: contentBlocker, configuration: configuration)
        torEndpoint = torProxy
    }

    /// Creates a tab around a ready configuration, e.g. the one WebKit hands over for a pop-up.
    init(kind: TabKind, contentBlocker: ContentBlocker, configuration: WKWebViewConfiguration) {
        self.kind = kind
        self.contentBlocker = contentBlocker
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        configureWebView()
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: AppearanceMode.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyForcedDark() }
        }
        userContentController.add(WeakScriptMessageHandler(target: self), contentWorld: .defaultClient,
                                  name: ContentBlocker.messageHandlerName)
        userContentController.add(WeakScriptMessageHandler(target: self), contentWorld: .defaultClient,
                                  name: PageTranslatorScript.messageName)
        userContentController.add(WeakScriptMessageHandler(target: self), contentWorld: .defaultClient,
                                  name: HiddenElements.messageName)
        userContentController.add(WeakScriptMessageHandler(target: self), contentWorld: .defaultClient,
                                  name: MediaScript.messageName)
        if kind.allowsPersistence {
            hiddenObserver = NotificationCenter.default.addObserver(
                forName: HiddenElements.didChange, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshHiddenElements() }
            }
        }
        installHiddenElementsScript()
        installCounterScript()
        contentBlocker.register(self)
        syncContentBlocking(for: nil)
    }

    private func configureWebView() {
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.underPageBackgroundColor = .textBackgroundColor
        observeWebView()
    }

    // MARK: Sleep

    /// Frees the page's memory: keeps title, address, icon and back/forward history, and
    /// swaps in an empty web view that has no web content process yet.
    func sleep() {
        guard !isAsleep, url != nil else { return }
        sleepingState = webView.interactionState
        observations.removeAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
        webView = WKWebView(frame: .zero, configuration: webView.configuration)
        isLoading = false
        isAsleep = true
        resetMedia()
    }

    /// Restores the page, history included. The web view reloads the current entry.
    func wake() {
        lastActive = Date()
        guard isAsleep else { return }
        isAsleep = false
        let savedURL = url
        configureWebView()
        if let sleepingState {
            webView.interactionState = sleepingState
        } else if let savedURL {
            webView.load(URLRequest(url: savedURL))
        }
        sleepingState = nil
    }

    // MARK: Cookie banners

    /// Rejects or accepts the page's cookie banner. Returns whether something was found in the
    /// main frame (frames are asked too, but cannot answer).
    @discardableResult
    func answerCookieBanner(_ action: CookieBanner.Action) async -> Bool {
        let call = "return window.\(CookieBanner.functionName) ? window.\(CookieBanner.functionName)(action) : false;"
        let result = try? await webView.callAsyncJavaScript(call, arguments: ["action": action.rawValue],
                                                            contentWorld: .page)
        let found = (result as? Bool) ?? false
        if found, action == .reject, kind.allowsPersistence { ProtectionStats.shared.addRejectedBanner() }
        return found
    }

    // MARK: Site identity

    /// Facts about the current site for the identity popover, read from the TLS certificate.
    var siteIdentity: SiteIdentity? {
        guard let url, let host = url.host() else { return nil }
        return SiteIdentity(host: host, isSecure: url.scheme == "https" || host.hasSuffix(".onion"),
                            trust: webView.serverTrust)
    }

    /// Releases web content; call when the tab is closed.
    func tearDown() {
        observations.removeAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        userContentController.removeAllScriptMessageHandlers()
    }

    // MARK: Navigation

    func load(_ url: URL) {
        loadError = nil
        if url.isFileURL {
            // Opened from Finder or another app. The page may read this one file, not its folder.
            webView.loadFileURL(url, allowingReadAccessTo: url)
            return
        }
        webView.load(GlobalPrivacyControl.request(for: TrackingParameters.cleanedIfWanted(url)))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reload() {
        // Read the failed URL before clearing the error: after a failed first load the web
        // view has no URL to reload.
        let failedURL = loadError?.url
        loadError = nil
        if webView.url == nil, let target = failedURL ?? url {
            webView.load(URLRequest(url: target))
        } else {
            webView.reload()
        }
    }

    func stopLoading() { webView.stopLoading() }

    // MARK: HTTPS only

    /// Opens a page over plain HTTP after the user confirmed it on the HTTPS error page.
    func loadInsecurely(_ url: URL) {
        guard let host = url.host?.lowercased() else { return }
        insecureHosts.insert(host)
        load(url)
    }

    var isInsecureAllowedForCurrentHost: Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return insecureHosts.contains(host)
    }

    /// Tor exit relays can read and change plain HTTP, so Tor tabs ask for HTTPS first.
    /// Normal tabs do too when "Vor unverschlüsselten Seiten warnen" is on (default), except for local addresses.
    /// Onion addresses are end-to-end encrypted by Tor itself and keep HTTP.
    private func httpsUpgrade(for url: URL) -> URL? {
        guard kind.isTor || SecurityPreferences.httpsOnlyEverywhere,
              url.scheme?.lowercased() == "http",
              let host = url.host?.lowercased(), !host.hasSuffix(".onion"),
              kind.isTor || !SecurityPreferences.isLocal(host),
              !insecureHosts.contains(host),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = "https"
        if components.port == 80 { components.port = nil }
        return components.url
    }

    private func showHTTPSUnavailable(for httpURL: URL) {
        pendingUpgrade = nil
        loadError = LoadError(
            url: httpURL,
            message: kind.isTor
                ? String(localized: "Diese Seite bietet keine verschlüsselte Verbindung an. Über Tor könnte der Ausgangsknoten unverschlüsselte Inhalte mitlesen und verändern.")
                : String(localized: "Diese Seite bietet keine verschlüsselte Verbindung an. Unverschlüsselt können andere im Netz, etwa im WLAN, mitlesen und Inhalte verändern."),
            insecureFallback: httpURL
        )
    }

    // MARK: Content blocking

    func setBlockingPaused(_ paused: Bool) {
        let host = ContentBlocker.normalizedHost(url?.host)
        if kind.allowsPersistence {
            contentBlocker.setPaused(paused, host: host)
        } else if let host {
            if paused { sessionPausedHosts.insert(host) } else { sessionPausedHosts.remove(host) }
        }
        syncContentBlocking(for: url)
        reload()
    }

    private func isPaused(host: String?) -> Bool {
        if kind.allowsPersistence { return contentBlocker.isPaused(host: host) }
        guard let host = ContentBlocker.normalizedHost(host) else { return false }
        return sessionPausedHosts.contains(host)
    }

    /// Installs or removes the compiled rule lists for the page about to load.
    private func syncContentBlocking(for targetURL: URL?) {
        let paused = isPaused(host: targetURL?.host)
        isBlockingPaused = paused
        userContentController.removeAllContentRuleLists()
        guard !paused, contentBlocker.isReady else { return }
        for list in contentBlocker.ruleLists {
            userContentController.add(list)
        }
    }

    private func installCounterScript() {
        // Only the counter lives in the isolated world; keep page-world scripts (Tor WebRTC guard).
        let pageScripts = userContentController.userScripts.filter {
            !$0.source.contains(ContentBlocker.messageHandlerName)
        }
        userContentController.removeAllUserScripts()
        pageScripts.forEach(userContentController.addUserScript)
        if let source = contentBlocker.counterScriptSource {
            userContentController.addUserScript(WKUserScript(
                source: source,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            ))
        }
    }

    fileprivate func handleCounterMessage(_ body: Any) {
        guard !isBlockingPaused,
              let dict = body as? [String: Any],
              let href = dict["href"] as? String,
              URL(string: href)?.host == webView.url?.host else { return }
        let hidden = dict["hidden"] as? Int ?? hiddenElements
        if kind.allowsPersistence { ProtectionStats.shared.addBlocked(hidden - hiddenElements) }
        hiddenElements = hidden

        guard let urls = dict["urls"] as? [String], !urls.isEmpty,
              let matcher = contentBlocker.matcher else { return }
        let token = pageToken
        let pageHost = webView.url?.host
        Task {
            let blocked = await Task.detached(priority: .utility) {
                matcher.countBlocked(urls, pageHost: pageHost)
            }.value
            guard token == pageToken else { return }
            blockedRequests += blocked
            if kind.allowsPersistence { ProtectionStats.shared.addBlocked(blocked) }
        }
    }

    // MARK: Observation

    private func observeWebView() {
        observations = [
            webView.observe(\.title, options: [.initial, .new]) { [weak self] webView, _ in
                self?.title = webView.title ?? ""
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] webView, _ in
                // Also follows the reset to nil when a first navigation turns into a download.
                self?.url = webView.url
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                self?.progress = webView.estimatedProgress
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] webView, _ in
                self?.isLoading = webView.isLoading
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] webView, _ in
                self?.canGoBack = webView.canGoBack
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] webView, _ in
                self?.canGoForward = webView.canGoForward
            },
        ]
    }

    // MARK: Favicon

    private func loadFavicon() {
        guard kind.allowsPersistence, let pageURL = webView.url else { return }
        let script = """
        (() => {
          const link = document.querySelector('link[rel~="icon"], link[rel="apple-touch-icon"]');
          return link ? link.href : null;
        })()
        """
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { [weak self] result in
            let declared = (try? result.get()).flatMap { $0 as? String }.flatMap(URL.init(string:))
            guard let iconURL = declared ?? FaviconService.fallbackURL(for: pageURL) else { return }
            Task { [weak self] in
                let image = await FaviconService.shared.icon(at: iconURL)
                guard let self, self.webView.url?.host == pageURL.host else { return }
                self.favicon = image
                if let image {
                    Favorites.shared.updateIcon(image, forHost: pageURL.host())
                    RecentVisits.shared.updateIcon(image, forHost: pageURL.host())
                }
            }
        }
    }
}

// MARK: - ContentBlockingClient

extension BrowserTab: ContentBlockingClient {
    func contentBlockerDidUpdate() {
        installCounterScript()
        syncContentBlocking(for: url)
    }
}

// MARK: - WKNavigationDelegate

extension BrowserTab: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences
    ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        guard let target = navigationAction.request.url else { return (.cancel, preferences) }

        // Hand non-web links (mailto:, tel:, app links) to macOS, but only on a user click.
        if let scheme = target.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data", "file"].contains(scheme) {
            if navigationAction.navigationType == .linkActivated, kind.allowsPersistence {
                NSWorkspace.shared.open(target)
            }
            return (.cancel, preferences)
        }

        // ⌥-click previews the link in a floating card (Zen's "Glance") instead of
        // WebKit's default of downloading it.
        if navigationAction.navigationType == .linkActivated,
           navigationAction.modifierFlags.contains(.option),
           !navigationAction.modifierFlags.contains(.command),
           target.scheme == "https" || target.scheme == "http" {
            delegate?.tab(self, requestsGlanceWith: target)
            return (.cancel, preferences)
        }

        // <a download>, blob: and data: links ask for a download explicitly.
        if navigationAction.shouldPerformDownload {
            return (.download, preferences)
        }

        // Links with click-tracking additions load again without them.
        if navigationAction.targetFrame?.isMainFrame ?? false,
           (navigationAction.request.httpMethod ?? "GET") == "GET",
           PrivacyPreferences.stripsTracking,
           let cleaned = TrackingParameters.cleaned(target) {
            DispatchQueue.main.async { [weak webView] in
                webView?.load(GlobalPrivacyControl.request(for: cleaned))
            }
            return (.cancel, preferences)
        }

        if navigationAction.targetFrame?.isMainFrame ?? false {
            if kind.isTor {
                let level = TorSecurityLevel.current
                preferences.allowsContentJavaScript = level.allowsJavaScript
                // Lockdown Mode also turns off JIT, WebGL, web fonts, PDF previews and more.
                // Only touched when wanted: setting it at all makes WebKit switch processes.
                if level.usesLockdownMode { preferences.isLockdownModeEnabled = true }
            }
            if let upgraded = httpsUpgrade(for: target) {
                // An HTTPS page that redirects back to the HTTP address it was upgraded from
                // has no secure version; stop instead of looping.
                if target == pendingUpgrade {
                    showHTTPSUnavailable(for: target)
                } else {
                    pendingUpgrade = target
                    DispatchQueue.main.async { [weak webView] in webView?.load(GlobalPrivacyControl.request(for: upgraded)) }
                }
                return (.cancel, preferences)
            }
        }

        // ⌘-click opens a background tab, ⇧⌘-click a foreground tab.
        if navigationAction.navigationType == .linkActivated,
           navigationAction.modifierFlags.contains(.command) {
            delegate?.tab(self, requestsNewTabWith: target,
                          select: navigationAction.modifierFlags.contains(.shift))
            return (.cancel, preferences)
        }

        if navigationAction.targetFrame?.isMainFrame ?? false {
            syncContentBlocking(for: target)
        }
        return (.allow, preferences)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame {
            isPDF = navigationResponse.response.mimeType == "application/pdf"
            pdfEditor = nil
        }
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?
            .lowercased() ?? ""
        guard disposition.hasPrefix("attachment") || !navigationResponse.canShowMIMEType else {
            return .allow
        }
        // Only top-level navigations may download; hidden frames must not drop files.
        return navigationResponse.isForMainFrame ? .download : .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView.url?.host != url?.host { favicon = nil }
        pageToken += 1
        hasCommittedNavigation = true
        wasUpgradedToHTTPS = pendingUpgrade != nil && webView.url?.scheme == "https"
        pendingUpgrade = nil
        blockedRequests = 0
        hiddenElements = 0
        translation = .none
        detectedLanguage = nil
        translationSourceIsManual = false
        isPickingElement = false
        resetMedia()
        applyZoom()
        userHiddenCount = hiddenSelectors(for: webView.url?.host).count
        applyForcedDark()
    }

    /// "Extrem-Dunkel": darkens light pages. Called early (commit) and again when the page
    /// has loaded, when its real background is known.
    func applyForcedDark() {
        let on = AppearanceMode.forcesDarkPages ? "true" : "false"
        webView.evaluateJavaScript("window.__marginForceDark && window.__marginForceDark(\(on))",
                                   in: nil, in: .defaultClient) { _ in }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadFavicon()
        applyForcedDark()
        detectPageLanguage()
        if kind.allowsPersistence, let url = webView.url {
            RecentVisits.shared.record(url: url, title: webView.title ?? "")
        }
        // Only when the user asked for it: answer the banner on every visit. Banners often
        // appear late, so try a few times.
        if let action = CookieBanner.automaticAction(host: webView.url?.host(), kind: kind) {
            Task { [weak self] in
                for delay in [300, 1200, 3000] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    if await self?.answerCookieBanner(action) == true { break }
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        delegate?.tab(self, didStart: download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        delegate?.tab(self, didStart: download)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    private func handle(_ error: Error) {
        let nsError = error as NSError
        // Cancelled loads and policy interruptions (e.g. cancelled downloads) are not errors.
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
        // WebKitErrorFrameLoadInterruptedByPolicyChange: the navigation became a download.
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 { return }
        let failingURL = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? url
        if let original = pendingUpgrade, failingURL?.host?.lowercased() == original.host?.lowercased() {
            showHTTPSUnavailable(for: original)
            return
        }
        // WebKit reports a refused or unreachable onion service as "bad URL" or a dead host.
        // The address is fine; say what actually happened.
        if kind.isTor, failingURL?.host?.lowercased().hasSuffix(".onion") == true,
           nsError.domain == NSURLErrorDomain,
           [NSURLErrorBadURL, NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost,
            NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut].contains(nsError.code) {
            loadError = LoadError(url: failingURL, message: String(localized: "Der Onion-Dienst ist gerade nicht erreichbar oder hat die Verbindung abgelehnt. Das liegt am Dienst selbst, nicht an Margin. Versuch es später noch einmal."))
            return
        }
        loadError = LoadError(url: failingURL, message: LoadError.message(for: nsError))
    }
}

// MARK: - WKUIDelegate

extension BrowserTab: WKUIDelegate {
    /// `window.open` / target=_blank: open as a new Margin tab that WebKit loads itself, so
    /// the opener relationship survives (login pop-ups report back through it). Only
    /// user-initiated windows get here, because `javaScriptCanOpenWindowsAutomatically` is off.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        WebViewFactory.prepareContentController(of: configuration, kind: kind)
        return delegate?.tab(self, requestsPopupWith: configuration)?.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        delegate?.tabRequestsClose(self)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        let alert = makeAlert(message: message, frame: frame)
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        let alert = makeAlert(message: message, frame: frame)
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Abbrechen"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        let alert = makeAlert(message: prompt, frame: frame)
        let field = NSTextField(string: defaultText ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Abbrechen"))
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        return panel.runModal() == .OK ? panel.urls : nil
    }

    private func makeAlert(message: String, frame: WKFrameInfo) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = frame.securityOrigin.host.isEmpty
            ? String(localized: "Diese Seite meldet:")
            : String(localized: "\(frame.securityOrigin.host) meldet:")
        alert.informativeText = message
        return alert
    }
}

// MARK: - Script messages

/// Breaks the retain cycle WKUserContentController → handler → tab → web view.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: BrowserTab?

    init(target: BrowserTab) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == PageTranslatorScript.messageName {
            target?.translateNewContent()
        } else if message.name == HiddenElements.messageName {
            target?.handlePickerMessage(message.body)
        } else if message.name == MediaScript.messageName {
            target?.handleMediaMessage(message.body, frame: message.frameInfo)
        } else {
            target?.handleCounterMessage(message.body)
        }
    }
}

// MARK: - Page tools

extension BrowserTab {
    // MARK: Zoom

    var canZoom: Bool { url != nil && !isPDF }

    /// One step larger (+1) or smaller (−1); remembered for the site.
    func zoom(by direction: Int) {
        setZoom(SiteZoom.next(from: zoom, by: direction))
    }

    func resetZoom() { setZoom(1) }

    private func setZoom(_ level: Double) {
        zoom = level
        webView.pageZoom = level
        let host = webView.url?.host
        if kind.allowsPersistence {
            SiteZoom.set(level, for: host)
        } else if let host = SiteZoom.normalized(host) {
            sessionZoom[host] = abs(level - 1) < 0.001 ? nil : level
        }
    }

    fileprivate func applyZoom() {
        let host = webView.url?.host
        let level = kind.allowsPersistence
            ? SiteZoom.level(for: host)
            : SiteZoom.normalized(host).flatMap { sessionZoom[$0] } ?? 1
        zoom = level
        if abs(webView.pageZoom - level) > 0.001 { webView.pageZoom = level }
    }

    // MARK: Hide elements

    fileprivate func hiddenSelectors(for host: String?) -> [String] {
        if kind.allowsPersistence { return HiddenElements.selectors(for: host) }
        return SiteZoom.normalized(host).flatMap { sessionHidden[$0] } ?? []
    }

    /// Starts the picker: the next clicks in the page hide what they hit.
    func startPickingElement() {
        guard url != nil, !isPickingElement else { return }
        isPickingElement = true
        webView.evaluateJavaScript(HiddenElements.pickerSource, in: nil, in: .defaultClient) { _ in }
    }

    func stopPickingElement() {
        guard isPickingElement else { return }
        isPickingElement = false
        webView.evaluateJavaScript(HiddenElements.stopPickerSource, in: nil, in: .defaultClient) { _ in }
    }

    /// Shows everything the user hid on this site again.
    func showHiddenElements() {
        let host = webView.url?.host
        if kind.allowsPersistence {
            HiddenElements.removeAll(for: host)
        } else if let host = SiteZoom.normalized(host) {
            sessionHidden[host] = nil
            refreshHiddenElements()
        }
        reload()
    }

    fileprivate func handlePickerMessage(_ body: Any) {
        guard let dict = body as? [String: Any] else { return }
        if dict["done"] as? Bool == true {
            isPickingElement = false
            return
        }
        guard let selector = dict["selector"] as? String, !selector.isEmpty else { return }
        let host = webView.url?.host
        if kind.allowsPersistence {
            HiddenElements.add(selector, for: host)
        } else if let host = SiteZoom.normalized(host) {
            var list = sessionHidden[host] ?? []
            if !list.contains(selector) { list.append(selector) }
            sessionHidden[host] = list
            refreshHiddenElements()
        }
        userHiddenCount = hiddenSelectors(for: host).count
    }

    private var hiddenRules: [String: [String]] {
        kind.allowsPersistence ? HiddenElements.allRules : sessionHidden
    }

    fileprivate func installHiddenElementsScript() {
        let others = userContentController.userScripts.filter { !$0.source.contains(HiddenElements.marker) }
        userContentController.removeAllUserScripts()
        others.forEach(userContentController.addUserScript)
        userContentController.addUserScript(WKUserScript(
            source: HiddenElements.styleSource(rules: hiddenRules),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
    }

    /// New rules: update the script for coming pages and apply them to this one right away.
    fileprivate func refreshHiddenElements() {
        installHiddenElementsScript()
        webView.evaluateJavaScript(HiddenElements.styleSource(rules: hiddenRules), in: nil, in: .defaultClient) { _ in }
        userHiddenCount = hiddenSelectors(for: webView.url?.host).count
    }

    // MARK: Media

    fileprivate func resetMedia() {
        playingFrames = [:]
        mediaFrame = nil
        hasMedia = false
        isPlayingMedia = false
        hasVideo = false
        isInPictureInPicture = false
    }

    fileprivate func handleMediaMessage(_ body: Any, frame: WKFrameInfo) {
        guard let dict = body as? [String: Any], let id = dict["frame"] as? String else { return }
        let playing = dict["playing"] as? Bool ?? false
        let video = dict["video"] as? Bool ?? false
        let pip = dict["pip"] as? Bool ?? false
        playingFrames[id] = playing
        if playing || video || pip || mediaFrame == nil { mediaFrame = frame }
        if playing {
            hasMedia = true
            mediaLastPlayed = Date()
        }
        isPlayingMedia = playingFrames.values.contains(true)
        if video { hasVideo = true }
        isInPictureInPicture = pip
    }

    private func callMedia(_ body: String, arguments: [String: Any] = [:]) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = try? await webView.callAsyncJavaScript(
                "return window.__marginMedia ? \(body) : false;",
                arguments: arguments, in: mediaFrame, contentWorld: .defaultClient
            )
        }
    }

    func toggleMediaPlayback() { callMedia("window.__marginMedia.toggle()") }

    func pauseMedia() { callMedia("window.__marginMedia.pause()") }

    /// Lifts the video into a floating window above all apps, or brings it back.
    /// `evaluateJavaScript` runs with a user gesture, which WebKit needs before it shows the
    /// floating window; `callAsyncJavaScript` does not, and the video then only claims to float.
    func setPictureInPicture(_ enter: Bool) {
        webView.evaluateJavaScript(PictureInPicture.script(enter: enter), in: mediaFrame, in: .page) { [weak self] result in
            guard let self, case .success(let answer) = result, let answer = answer as? String else { return }
            switch answer {
            case "in": self.isInPictureInPicture = true
            case "out", "none": self.isInPictureInPicture = false
            default: break
            }
            // A covered browser window must not put the floating video's page to sleep.
            PictureInPicture.setOcclusionDetection(self.webView, enabled: !self.isInPictureInPicture)
        }
    }
}

extension TrackingParameters {
    static func cleanedIfWanted(_ url: URL) -> URL {
        guard PrivacyPreferences.stripsTracking else { return url }
        return cleaned(url) ?? url
    }
}
