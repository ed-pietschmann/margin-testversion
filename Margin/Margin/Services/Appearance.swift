import AppKit
import WebKit

/// Light, dark or system look for Margin, plus "Extrem-Dunkel": dark chrome and pages made
/// dark too. Pages that bring their own dark design keep it; light pages get inverted, with
/// photos and videos turned back so they look normal.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark, extraDark

    static let key = "Appearance.mode"
    static let didChange = Notification.Name("MarginAppearanceDidChange")

    var id: String { rawValue }

    var name: String {
        switch self {
        case .system: String(localized: "Wie das System")
        case .light: String(localized: "Hell")
        case .dark: String(localized: "Dunkel")
        case .extraDark: String(localized: "Extrem-Dunkel")
        }
    }

    var detail: String {
        switch self {
        case .system: String(localized: "Folgt der Einstellung von macOS.")
        case .light: String(localized: "Margin bleibt hell, auch wenn macOS dunkel ist.")
        case .dark: String(localized: "Margin ist dunkel. Seiten mit eigenem dunklen Design zeigen es.")
        case .extraDark: String(localized: "Margin ist dunkel, und auch helle Seiten werden dunkel gemacht. Bilder und Videos bleiben wie sie sind.")
        }
    }

    static var current: AppearanceMode {
        AppearanceMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }

    /// Whether light pages are darkened.
    static var forcesDarkPages: Bool { current == .extraDark }

    @MainActor private static var applied: AppearanceMode?
    @MainActor private static var defaultsObserver: Any?

    /// Applies the mode now and again whenever the setting changes, from the menu bar or the
    /// settings window alike.
    @MainActor static func startFollowingSetting() {
        apply()
        guard defaultsObserver == nil else { return }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if applied != current { apply() }
            }
        }
    }

    /// Sets the look of every Margin window and tells tabs to update their pages.
    @MainActor static func apply() {
        applied = current
        switch current {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark, .extraDark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// Defines `__marginForceDark(on)` in Margin's own script world. The page cannot see or
    /// call it; the style it adds is ordinary page CSS.
    static let forceDarkScript = WKUserScript(
        source: """
        (() => {
          const ID = "margin-force-dark";
          const luminance = (color) => {
            const m = color.match(/rgba?\\(([^)]+)\\)/);
            if (!m) return null;
            const [r, g, b, a = 1] = m[1].split(",").map((v) => parseFloat(v));
            if (a < 0.1) return null;
            return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
          };
          // The page's own background, ignoring Margin's filter (filters do not change it).
          const pageIsDark = () => {
            for (const el of [document.body, document.documentElement]) {
              if (!el) continue;
              const l = luminance(getComputedStyle(el).backgroundColor);
              if (l !== null) return l < 0.4;
            }
            return false;
          };
          window.__marginForceDark = (on) => {
            const existing = document.getElementById(ID);
            if (!on || (document.body && pageIsDark())) { if (existing) existing.remove(); return; }
            if (existing) return;
            const style = document.createElement("style");
            style.id = ID;
            style.textContent = `
              html { filter: invert(1) hue-rotate(180deg) !important; background: #fff !important; }
              img, video, picture, canvas, iframe, embed, object, svg image,
              [style*="background-image"] { filter: invert(1) hue-rotate(180deg) !important; }
            `;
            (document.head || document.documentElement).appendChild(style);
          };
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true,
        in: .defaultClient
    )
}
