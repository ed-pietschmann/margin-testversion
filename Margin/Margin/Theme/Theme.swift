import AppKit
import SwiftUI

/// Margin's design tokens. Margin looks like a first-class Mac app (system font, rounded controls,
/// colors that follow light and dark mode) but carries Pilcr's palette: a quiet near-black frame
/// in dark mode and one Pilcr orange as the only accent. Tor gets purple everywhere so it never
/// looks like a normal tab.
enum Theme {
    // MARK: Surfaces
    /// Window and top bar.
    static let background = Color(nsColor: .windowBackgroundColor)
    /// The window frame around the page in dark mode: Pilcr ink #1A1712, the warm near-black of
    /// the brand system. Light mode keeps the translucent macOS sidebar material.
    static let darkFrame = Color(nsColor: NSColor(srgbRed: 0x1A/255, green: 0x17/255, blue: 0x12/255, alpha: 1))
    /// Pages Margin draws itself (start page, error page): white in light mode.
    static let page = Color(nsColor: .textBackgroundColor)
    /// Resting fill of fields and pressed buttons.
    static let fieldFill = Color.primary.opacity(0.06)
    /// Raised fill on the translucent frame: the selected tab, the address field.
    static let raisedFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.12)
            : NSColor.white.withAlphaComponent(0.78)
    })
    /// Cards Margin draws on its own pages (the start page hub): white in light mode, a lifted
    /// grey in dark mode.
    static let raisedCard = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.07)
            : NSColor.white
    })
    static let hoverFill = Color.primary.opacity(0.07)
    static let pressedFill = Color.primary.opacity(0.13)
    static let selectedFill = Color.primary.opacity(0.10)

    // MARK: Text
    static let label = Color(nsColor: .labelColor)
    static let secondaryLabel = Color(nsColor: .secondaryLabelColor)
    static let tertiaryLabel = Color(nsColor: .tertiaryLabelColor)

    // MARK: Lines
    static let separator = Color(nsColor: .separatorColor)

    // MARK: Accents
    /// Pilcr amber #FFB020, the brand color. The brand system allows amber on ink but never as
    /// a foreground on light grounds (1.9:1), so light mode uses Pilcr umber #8A4B12 instead.
    static let amber = Color(nsColor: NSColor(srgbRed: 1.0, green: 0xB0/255, blue: 0x20/255, alpha: 1))
    static let brandNS = NSColor(name: "PilcrAccent") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.0, green: 0xB0/255, blue: 0x20/255, alpha: 1)        // amber
            : NSColor(srgbRed: 0x8A/255, green: 0x4B/255, blue: 0x12/255, alpha: 1)   // umber
    }
    static let accent = Color(nsColor: brandNS)
    /// Warnings and errors: Pilcr alert #A33A12 ("amber is never an error color"), lifted on
    /// dark grounds for contrast.
    static let warning = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.88, green: 0.36, blue: 0.20, alpha: 1)
            : NSColor(srgbRed: 0xA3/255, green: 0x3A/255, blue: 0x12/255, alpha: 1)
    })
    static let success = Color(nsColor: .systemGreen)
    /// Tor tabs get their own, unmistakable accent so they never look like normal tabs.
    static let tor = Color(nsColor: .systemPurple)
    static let torFill = tor.opacity(0.14)
    /// Incognito tabs: graphite, quiet but clearly not a normal tab.
    static let incognito = Color(nsColor: .systemGray)
    static let incognitoFill = incognito.opacity(0.2)

    /// Accent of a tab kind: nil for normal tabs.
    static func tint(for kind: TabKind) -> Color? {
        switch kind {
        case .standard: nil
        case .incognito: incognito
        case .tor: tor
        }
    }

    // MARK: Metrics
    static let sidebarWidth: CGFloat = 248
    static let topBarHeight: CGFloat = 52
    static let adSlotWidth: CGFloat = 200
    static let controlRadius: CGFloat = 7
    static let fieldRadius: CGFloat = 9
    /// The page card floating inside the window frame.
    static let cardRadius: CGFloat = 10
    static let cardInset: CGFloat = 8

    // MARK: Type
    static func font(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

/// Small heading above a group of controls, like the section titles in macOS settings.
struct SectionLabel: View {
    let text: String
    var color: Color = Theme.secondaryLabel

    init(_ text: String, color: Color = Theme.secondaryLabel) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(Theme.font(11, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

/// Keyboard shortcut hint, e.g. "⌘T".
struct ShortcutHint: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.font(11))
            .foregroundStyle(Theme.tertiaryLabel)
            .accessibilityHidden(true)
    }
}

/// Toolbar-style icon button: no chrome at rest, a soft rounded fill on hover and press.
struct ChromeButtonStyle: ButtonStyle {
    var isActive = false
    var tint: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        ChromeButtonBody(configuration: configuration, isActive: isActive, tint: tint)
    }

    private struct ChromeButtonBody: View {
        let configuration: Configuration
        let isActive: Bool
        let tint: Color
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(foreground)
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(RoundedRectangle(cornerRadius: Theme.controlRadius))
                .background(
                    RoundedRectangle(cornerRadius: Theme.controlRadius)
                        .fill(fill)
                )
                .onHover { isHovering = $0 }
                .animation(.easeOut(duration: 0.12), value: isHovering)
        }

        private var fill: Color {
            guard isEnabled else { return .clear }
            if configuration.isPressed { return Theme.pressedFill }
            return isHovering ? Theme.hoverFill : .clear
        }

        private var foreground: Color {
            if !isEnabled { return Theme.tertiaryLabel.opacity(0.6) }
            if isActive { return tint }
            return isHovering || configuration.isPressed ? Theme.label : Theme.secondaryLabel
        }
    }
}

/// Wraps `NSVisualEffectView` for the translucent sidebar.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
    }
}
