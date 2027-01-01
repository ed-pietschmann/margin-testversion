import Network
import WebKit

/// Builds the `WKWebViewConfiguration` for each tab kind. Every tab gets its own configuration
/// and `WKUserContentController`, so rule lists and scripts can differ per tab.
enum WebViewFactory {
    /// Appended to WebKit's user agent so sites treat Margin like the Safari that ships with
    /// the same WebKit. Taken from the installed Safari, so Margin never looks outdated, which
    /// would also make Tor tabs stand out.
    static let applicationNameForUserAgent = "Version/\(installedSafariVersion) Safari/605.1.15"

    private static var installedSafariVersion: String {
        let info = Bundle(url: URL(fileURLWithPath: "/Applications/Safari.app"))?.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String else { return "26.0" }
        // Safari reports major.minor in its user agent.
        let parts = version.split(separator: ".").prefix(2)
        return parts.count == 2 ? parts.joined(separator: ".") : "\(version).0"
    }

    /// Returns `nil` for a Tor tab without a running proxy: Tor tabs fail closed.
    static func makeConfiguration(kind: TabKind, torProxy: TorProxyEndpoint?) -> WKWebViewConfiguration? {
        let configuration = WKWebViewConfiguration()
        configuration.applicationNameForUserAgent = applicationNameForUserAgent
        configuration.mediaTypesRequiringUserActionForPlayback = AutoplayPolicy.current.requiringUserAction
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        // Pop-ups: only windows opened by a user gesture reach `createWebViewWith`.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        enablePictureInPicture(in: configuration.preferences)

        switch kind {
        case .standard:
            configuration.websiteDataStore = .default()

        case .incognito:
            // Its own store per tab: nothing is shared with normal tabs or kept afterwards.
            configuration.websiteDataStore = .nonPersistent()

        case .tor:
            guard let torProxy, let socksPort = NWEndpoint.Port(rawValue: torProxy.port) else {
                return nil
            }
            let store = WKWebsiteDataStore.nonPersistent()
            let proxy = ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: socksPort))
            // Per-tab SOCKS credentials: the helper keeps this tab's streams on circuits of their
            // own and picks exits in the tab's country.
            proxy.applyCredential(username: torProxy.isolationKey, password: torProxy.socksPassword)
            store.proxyConfigurations = [proxy]
            configuration.websiteDataStore = store
            disablePeerConnections(in: configuration.preferences)
        }
        prepareContentController(of: configuration, kind: kind)
        return configuration
    }

    /// Gives a configuration its own content controller with the scripts its kind needs.
    ///
    /// Also used for pop-ups: WebKit hands `createWebViewWith` a copy of the opener's
    /// configuration, which would otherwise share the opener's controller (rule lists,
    /// counter handler, pause state). Data store and proxy stay inherited, so a pop-up of a
    /// Tor tab remains a Tor tab.
    static func prepareContentController(of configuration: WKWebViewConfiguration, kind: TabKind) {
        configuration.userContentController = WKUserContentController()
        configuration.userContentController.addUserScript(CookieBanner.script)
        configuration.userContentController.addUserScript(AppearanceMode.forceDarkScript)
        configuration.userContentController.addUserScript(MediaScript.script)
        if PrivacyPreferences.sendsGlobalPrivacyControl {
            configuration.userContentController.addUserScript(GlobalPrivacyControl.script)
        }
        if kind.isTor {
            configuration.userContentController.addUserScript(disableWebRTCScript)
            configuration.userContentController.addUserScript(screenScript)
            configuration.userContentController.addUserScript(languageScript)
        }
    }

    /// WebKit turns picture in picture off for apps other than Safari: videos then report
    /// "NotSupportedError". There is no public switch on macOS; use the internal preference
    /// when this WebKit has it, like the WebRTC switch below.
    private static func enablePictureInPicture(in preferences: WKPreferences) {
        let set = NSSelectorFromString("_setAllowsPictureInPictureMediaPlayback:")
        guard preferences.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: set), to: Setter.self)(preferences, set, true)
    }

    /// WebRTC sends UDP around the SOCKS proxy and can reveal the real IP. WebKit has no public
    /// switch, so use the internal preference when this WebKit has it; the script below
    /// removes the APIs as a second line of defense.
    private static func disablePeerConnections(in preferences: WKPreferences) {
        guard preferences.responds(to: NSSelectorFromString("_setPeerConnectionEnabled:")) else { return }
        preferences.setValue(false, forKey: "peerConnectionEnabled")
    }

    /// Reports the (letterboxed) viewport as screen and window size, so pages in Tor tabs do
    /// not learn the display resolution or window position. A script-level override: careful
    /// scripts can still detect it, and CSS media queries on device size are not covered.
    private static let screenScript = WKUserScript(
        source: """
        (() => {
          const define = (target, name, get) => {
            try { Object.defineProperty(target, name, { get, configurable: true, enumerable: true }); } catch (e) {}
          };
          const width = () => window.innerWidth;
          const height = () => window.innerHeight;
          const zero = () => 0;
          for (const [name, get] of [["width", width], ["height", height], ["availWidth", width],
                                     ["availHeight", height], ["availLeft", zero], ["availTop", zero]]) {
            define(Screen.prototype, name, get);
          }
          for (const [name, get] of [["outerWidth", width], ["outerHeight", height], ["screenX", zero],
                                     ["screenY", zero], ["screenLeft", zero], ["screenTop", zero]]) {
            define(window, name, get);
          }
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: .page
    )

    /// Makes Tor tabs report US English like most Tor users, instead of the system language:
    /// `navigator.language(s)` and the default locale of `Intl` and `toLocale…String`.
    /// Script-level only: the Accept-Language header still follows macOS, since WebKit has no
    /// public per-tab setting for it.
    private static let languageScript = WKUserScript(
        source: """
        (() => {
          const locale = "en-US";
          const define = (target, name, value) => {
            try { Object.defineProperty(target, name, { get: () => value, configurable: true, enumerable: true }); } catch (e) {}
          };
          define(Navigator.prototype, "language", locale);
          define(Navigator.prototype, "languages", Object.freeze([locale, "en"]));
          const fallback = (locales) => (locales === undefined ? locale : locales);
          for (const name of ["DateTimeFormat", "NumberFormat", "Collator", "PluralRules",
                              "RelativeTimeFormat", "ListFormat", "DisplayNames", "Segmenter"]) {
            const Original = Intl[name];
            if (typeof Original !== "function") continue;
            const Wrapped = function (locales, options) {
              return new.target ? new Original(fallback(locales), options) : Original(fallback(locales), options);
            };
            Wrapped.prototype = Original.prototype;
            Wrapped.supportedLocalesOf = Original.supportedLocalesOf;
            try { Object.defineProperty(Wrapped, "name", { value: name }); } catch (e) {}
            Intl[name] = Wrapped;
          }
          const wrapLocale = (proto, names) => {
            for (const name of names) {
              const original = proto[name];
              if (typeof original !== "function") continue;
              proto[name] = function (locales, ...rest) { return original.call(this, fallback(locales), ...rest); };
            }
          };
          wrapLocale(Date.prototype, ["toLocaleString", "toLocaleDateString", "toLocaleTimeString"]);
          wrapLocale(Number.prototype, ["toLocaleString"]);
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: .page
    )

    /// WebRTC can leak the real IP around the proxy, so Tor tabs remove the APIs before any
    /// page script runs. WebKit has no public switch for this yet; revisit when it does.
    private static let disableWebRTCScript = WKUserScript(
        source: """
        (() => {
          const names = ["RTCPeerConnection", "webkitRTCPeerConnection", "RTCDataChannel",
                         "RTCRtpSender", "RTCRtpReceiver", "RTCIceCandidate", "RTCSessionDescription"];
          // Interface objects are configurable own properties of the global, so deleting them
          // makes `"RTCPeerConnection" in window` false. Do not redefine them afterwards:
          // any property, even one holding undefined, makes the `in` check true again.
          for (const name of names) {
            try { delete window[name]; } catch (e) {}
          }
          try { delete Navigator.prototype.mediaDevices; } catch (e) {}
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: .page
    )
}
