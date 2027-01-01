import Foundation

/// How much page code Tor tabs may run. Applies to every Tor tab from its next navigation on.
///
/// `safest` turns off page JavaScript and enables Lockdown Mode for the tab, which removes
/// most fingerprinting and exploit surface at the cost of breaking interactive sites, similar
/// to Tor Browser's "Safest" level.
/// Margin's own injected scripts (WebRTC removal, screen size) keep running either way.
enum TorSecurityLevel: String, CaseIterable, Identifiable {
    case standard
    case safest

    static let defaultsKey = "Tor.securityLevel"

    /// Read on every Tor navigation; views observe it through `@AppStorage(defaultsKey)`.
    static var current: TorSecurityLevel {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .standard
    }

    var id: String { rawValue }

    var allowsJavaScript: Bool { self == .standard }

    /// macOS Lockdown Mode for this tab's pages only: no JIT, WebGL, web fonts, risky media
    /// formats and more, on top of JavaScript being off.
    var usesLockdownMode: Bool { self == .safest }

    var title: String {
        switch self {
        case .standard: String(localized: "Standard")
        case .safest: String(localized: "Am sichersten")
        }
    }

    var detail: String {
        switch self {
        case .standard:
            String(localized: "Alle Funktionen von Seiten bleiben erhalten.")
        case .safest:
            String(localized: "JavaScript aus, dazu der Blockierungsmodus von macOS (keine Web-Schriften, kein WebGL, kein JIT). Viele Seiten funktionieren eingeschränkt, Angriffe und Fingerprinting werden deutlich schwerer.")
        }
    }
}
