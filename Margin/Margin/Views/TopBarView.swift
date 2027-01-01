import SwiftUI

/// Navigation buttons, address bar and blocker badge above the web content.
/// Also a window drag handle and home of the loading progress line.
struct TopBarView: View {
    let state: BrowserState

    private static let trafficLightClearance: CGFloat = 78

    var body: some View {
        let tab = state.selectedTab
        let isTor = tab?.kind.isTor ?? false

        HStack(spacing: 4) {
            Button { state.isSidebarVisible.toggle() } label: {
                Image(systemName: "sidebar.left").font(.system(size: 14))
            }
            .buttonStyle(ChromeButtonStyle())
            .accessibilityLabel(state.isSidebarVisible
                  ? String(localized: "Seitenleiste ausblenden")
                  : String(localized: "Seitenleiste einblenden"))
            .help(state.isSidebarVisible
                  ? String(localized: "Seitenleiste ausblenden (⌃⌘S)")
                  : String(localized: "Seitenleiste einblenden (⌃⌘S)"))
            .padding(.trailing, 4)

            Button { tab?.goBack() } label: {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(ChromeButtonStyle())
            .disabled(!(tab?.canGoBack ?? false))
            .help(String(localized: "Zurück (⌘[)"))

            Button { tab?.goForward() } label: {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(ChromeButtonStyle())
            .disabled(!(tab?.canGoForward ?? false))
            .help(String(localized: "Vor (⌘])"))

            Button {
                if tab?.isLoading == true { tab?.stopLoading() } else { tab?.reload() }
            } label: {
                Image(systemName: tab?.isLoading == true ? "xmark" : "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(ChromeButtonStyle())
            .disabled(tab == nil || tab?.isBlank == true)
            .help(tab?.isLoading == true
                  ? String(localized: "Laden stoppen")
                  : String(localized: "Neu laden (⌘R)"))

            AddressBarView(state: state)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)

            if let tab {
                TranslateButton(tab: tab)
                if tab.isPDF && tab.pdfEditor == nil {
                    Button { tab.openPDFEditor() } label: {
                        Image(systemName: "pencil.and.outline").font(.system(size: 14, weight: .medium))
                    }
                    .buttonStyle(ChromeButtonStyle())
                    .help(String(localized: "PDF bearbeiten: markieren, ausfüllen, unterschreiben"))
                    .accessibilityLabel(String(localized: "PDF bearbeiten"))
                }
            }
            RecordingIndicator()
            CaptureMenu(state: state)

            if isTor, let tab {
                TorBadgeView(tab: tab, state: state)
            }
            if tab?.kind.isIncognito == true {
                IncognitoBadgeView(state: state)
            }

            if let tab {
                BlockerBadgeView(tab: tab, contentBlocker: state.contentBlocker)
            }
        }
        .padding(.horizontal, 10)
        // Without the sidebar the traffic lights float over the top bar; keep clear of them.
        .padding(.leading, state.isSidebarVisible || state.isCompact ? 0 : Self.trafficLightClearance)
        .frame(height: Theme.topBarHeight)
        .background(WindowDragArea())
        .overlay(alignment: .bottom) {
            ProgressLine(
                progress: tab?.progress ?? 0,
                isLoading: tab?.isLoading ?? false,
                color: tab.flatMap { Theme.tint(for: $0.kind) } ?? Theme.accent
            )
        }
    }
}

/// Hairline under the top bar; turns into a thin accent bar while a page loads.
private struct ProgressLine: View {
    let progress: Double
    let isLoading: Bool
    let color: Color

    var body: some View {
        ZStack(alignment: .leading) {
            GeometryReader { proxy in
                Rectangle()
                    .fill(color)
                    .frame(width: proxy.size.width * max(0.04, progress))
                    .animation(.easeOut(duration: 0.25), value: progress)
            }
            .frame(height: 2)
            .opacity(isLoading ? 1 : 0)
            .animation(.easeOut(duration: 0.3), value: isLoading)
        }
        .frame(height: 2, alignment: .bottom)
    }
}
