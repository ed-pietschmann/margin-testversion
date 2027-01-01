import SwiftUI

/// Solid "Inkognito" capsule in the top bar, the counterpart of the Tor badge.
/// A click explains what an incognito tab keeps and what it does not hide.
struct IncognitoBadgeView: View {
    let state: BrowserState

    @State private var isShowingDetails = false
    @State private var isHovering = false

    var body: some View {
        Button {
            isShowingDetails.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 12, weight: .semibold))
                Text("Inkognito")
                    .font(Theme.font(12, weight: .semibold))
            }
            // Solid ink capsule: unmistakable in light and dark without borrowing Tor's purple.
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(Color.primary.opacity(isHovering ? 0.7 : 0.85)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(String(localized: "Inkognito-Tab: nichts wird gespeichert"))
        .accessibilityLabel(String(localized: "Inkognito-Tab"))
        .popover(isPresented: $isShowingDetails, arrowEdge: .bottom) {
            IncognitoDetailsView(state: state) { isShowingDetails = false }
        }
    }
}

private struct IncognitoDetailsView: View {
    let state: BrowserState
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Theme.incognitoFill).frame(width: 32, height: 32)
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.incognito)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Inkognito-Tab")
                        .font(Theme.font(14, weight: .semibold))
                    Text("Alles verschwindet, wenn du den Tab schließt.")
                        .font(Theme.font(11))
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 7) {
                row("clock.arrow.circlepath", "Kein Verlauf, keine gespeicherten Eingaben")
                row("cylinder.split.1x2", "Cookies und Cache nur für diesen Tab")
                row("globe", "Übersetzt nur auf dem Mac, nie online")
                if MarginAds.isAvailable { row("rectangle.slash", "Keine Werbung von Margin") }
            }

            Divider()

            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.warning)
                Text("Nicht anonym: Websites und dein Netz sehen weiter deine IP-Adresse. Dafür gibt es Tor.")
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if state.canOpenTorTab {
                Button {
                    dismiss()
                    state.openTorTab()
                } label: {
                    Label("Tor-Tab öffnen", systemImage: "lock.shield")
                }
                .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func row(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.incognito)
                .frame(width: 14)
            Text(text).font(Theme.font(12))
        }
    }
}

/// Small solid capsule marking incognito tabs in the sidebar, like `TorTag`.
struct IncognitoTag: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "eye.slash").font(.system(size: 8, weight: .bold))
            Text("Inkognito").font(Theme.font(10, weight: .semibold))
        }
        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
        .padding(.horizontal, 6)
        .frame(height: 16)
        .background(Capsule().fill(Color.primary.opacity(0.8)))
        .fixedSize()
    }
}
