import Foundation

/// The kind of a tab decides its data store, network path and what the chrome may show.
enum TabKind: Equatable {
    /// Regular tab: shared persistent data store, content blocker, Margin ad surface allowed.
    case standard
    /// Incognito tab: normal network, but a non-persistent data store of its own. Cookies,
    /// logins and history are gone when the tab closes. No ads, no favicons kept.
    case incognito
    /// Private Tor tab: non-persistent data store, SOCKS5 proxy to the local Tor client,
    /// WebRTC disabled, no favicons fetched outside the proxy, no ads and no tracking.
    case tor

    var isTor: Bool { self == .tor }
    var isIncognito: Bool { self == .incognito }
    /// Leaves no traces: Tor and incognito tabs.
    var isPrivate: Bool { self != .standard }

    /// Whether Margin's own ad surface may be shown next to this tab.
    var allowsMarginAds: Bool { self == .standard }

    /// Whether anything about this tab (history, site settings, favicons) may be persisted.
    var allowsPersistence: Bool { self == .standard }
}
