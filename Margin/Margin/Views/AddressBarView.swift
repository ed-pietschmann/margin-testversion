import AppKit
import SwiftUI

/// URL and search field. Like Safari it shows only the site's host while idle and the full
/// address once focused (click or ⌘L).
struct AddressBarView: View {
    let state: BrowserState

    @State private var text = ""
    // Read so the prompt follows a change of search engine right away.
    @AppStorage(SearchEngine.key) private var engine = SearchEngine.duckDuckGo
    @AppStorage(SearchEngine.customTemplateKey) private var customTemplate = ""
    @State private var isHovering = false
    @State private var isShowingIdentity = false
    @FocusState private var isFocused: Bool

    private var tab: BrowserTab? { state.selectedTab }
    private var isTor: Bool { tab?.kind.isTor ?? false }

    /// Host shown while idle, without "www.".
    private var idleHost: String? {
        guard let host = tab?.url?.host(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var body: some View {
        HStack(spacing: 7) {
            Button { isShowingIdentity.toggle() } label: {
                securityIndicator
                    .frame(width: 14, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(tab?.url == nil || isFocused)
            .help(String(localized: "Seiten-Ausweis: wer hinter dieser Seite steht"))
            .popover(isPresented: $isShowingIdentity, arrowEdge: .bottom) {
                if let tab { SiteIdentityView(tab: tab) }
            }

            ZStack(alignment: .leading) {
                TextField(
                    "",
                    text: $text,
                    prompt: Text(prompt)
                        .foregroundStyle(Theme.tertiaryLabel)
                )
                .textFieldStyle(.plain)
                .font(Theme.font(13))
                .foregroundStyle(Theme.label)
                .focused($isFocused)
                .onSubmit(submit)
                .onExitCommand {
                    syncText()
                    isFocused = false
                }
                .autocorrectionDisabled()
                .opacity(showsHost ? 0 : 1)

                if showsHost, let idleHost {
                    Text(idleHost)
                        .font(Theme.font(13, weight: .medium))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .allowsHitTesting(false)
                }
            }

            if !isFocused, let tab, tab.canZoom, abs(tab.zoom - 1) > 0.001 {
                ZoomBadge(tab: tab)
            }

            if !isFocused, isHovering, tab?.isBlank == false {
                ShortcutHint("⌘L")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: Theme.fieldRadius)
                .fill(isFocused ? Theme.page : Theme.raisedFill.opacity(isHovering ? 1 : 0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.fieldRadius)
                .strokeBorder(isFocused ? focusColor.opacity(0.7) : .clear, lineWidth: 2)
        )
        .shadow(color: .black.opacity(isFocused ? 0.10 : 0.04), radius: isFocused ? 4 : 1, y: 0.5)
        .contentShape(RoundedRectangle(cornerRadius: Theme.fieldRadius))
        .onTapGesture { if !isFocused { focusAndSelectAll() } }
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isFocused)
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .onAppear {
            syncText()
            if state.isAddressFocusPending { focusAndSelectAll() }
        }
        .onChange(of: tab?.url) { _, _ in if !isFocused { syncText() } }
        .onChange(of: state.selectedTabID) { _, _ in
            syncText()
            if tab?.isBlank == false { isFocused = false }
        }
        .onChange(of: state.addressFocusRequest) { _, _ in focusAndSelectAll() }
        .onChange(of: isFocused) { _, focused in if !focused { syncText() } }
    }

    private var showsHost: Bool { !isFocused && idleHost != nil }
    private var focusColor: Color { tab.flatMap { Theme.tint(for: $0.kind) } ?? Theme.accent }

    private var prompt: String {
        // `engine` and `customTemplate` are read so SwiftUI redraws when they change.
        _ = (engine, customTemplate)
        let name = SearchEngine.currentName
        return tab?.kind.isPrivate == true
            ? String(localized: "Privat mit \(name) suchen oder Adresse eingeben")
            : String(localized: "Mit \(name) suchen oder Adresse eingeben")
    }

    @ViewBuilder
    private var securityIndicator: some View {
        if let url = tab?.url, !isFocused {
            if url.scheme == "https" || url.host()?.hasSuffix(".onion") == true {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.secondaryLabel)
                    .help(String(localized: "Verschlüsselte Verbindung"))
                    .accessibilityLabel(String(localized: "Verschlüsselte Verbindung"))
            } else {
                Image(systemName: "lock.open.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.warning)
                    .help(String(localized: "Unverschlüsselte Verbindung"))
                    .accessibilityLabel(String(localized: "Unverschlüsselte Verbindung"))
            }
        } else {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.tertiaryLabel)
        }
    }

    private func submit() {
        state.submitAddress(text)
        isFocused = false
    }

    private func syncText() {
        text = tab?.url?.absoluteString ?? ""
    }

    private func focusAndSelectAll() {
        state.isAddressFocusPending = false
        isFocused = true
        // The field editor only exists after focus lands; select its contents on the next turn.
        DispatchQueue.main.async {
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
    }
}
