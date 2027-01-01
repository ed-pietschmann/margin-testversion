import SwiftUI

/// Per-page blocked count in the top bar, with a popover to pause blocking on this site.
struct BlockerBadgeView: View {
    let tab: BrowserTab
    let contentBlocker: ContentBlocker

    @State private var isShowingDetails = false

    private var isActive: Bool { contentBlocker.isReady && !tab.isBlockingPaused }

    var body: some View {
        Button {
            isShowingDetails.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isActive ? "shield.lefthalf.filled" : "shield.slash")
                    .font(.system(size: 13, weight: .medium))
                if isActive && tab.blockedTotal > 0 {
                    Text("\(tab.blockedTotal)")
                        .font(Theme.font(12, weight: .medium))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.2), value: tab.blockedTotal)
                }
            }
            .padding(.horizontal, 6)
        }
        .buttonStyle(ChromeButtonStyle(isActive: isActive && tab.blockedTotal > 0, tint: Theme.success))
        .help(isActive
              ? String(localized: "\(tab.blockedTotal) Werbung und Tracker blockiert")
              : String(localized: "Blocker pausiert"))
        .accessibilityLabel(String(localized: "Blocker"))
        .popover(isPresented: $isShowingDetails, arrowEdge: .bottom) {
            BlockerDetailsView(tab: tab, contentBlocker: contentBlocker) { isShowingDetails = false }
        }
    }
}

private struct BlockerDetailsView: View {
    let tab: BrowserTab
    let contentBlocker: ContentBlocker
    /// Closes the popover, so the page is free for the element picker.
    var dismiss: () -> Void = {}

    private var host: String {
        tab.url?.host ?? String(localized: "dieser Seite")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(tab.isBlockingPaused ? 0 : tab.blockedTotal)")
                    .font(Theme.font(28, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tab.isBlockingPaused ? Theme.tertiaryLabel : Theme.label)
                    .contentTransition(.numericText())
                Text("blockiert auf \(host)")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 24) {
                stat(String(localized: "Anfragen"), tab.blockedRequests)
                stat(String(localized: "Ausgeblendet"), tab.hiddenElements)
            }

            Divider()

            Toggle(isOn: Binding(
                get: { tab.isBlockingPaused },
                set: { tab.setBlockingPaused($0) }
            )) {
                Text("Auf dieser Seite pausieren")
                    .font(Theme.font(13))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(tab.url?.host == nil || !contentBlocker.isReady)

            Divider()

            CookieBannerSection(tab: tab)

            Divider()

            HideElementsSection(tab: tab, onStart: dismiss)

            Divider()

            footnote
        }
        .padding(16)
        .frame(width: 290)
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(tab.isBlockingPaused ? 0 : value)")
                .font(Theme.font(15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.label)
            Text(label)
                .font(Theme.font(11))
                .foregroundStyle(Theme.secondaryLabel)
        }
    }

    @ViewBuilder
    private var footnote: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(String(localized: "Filterlisten"))
            ForEach(contentBlocker.lists) { list in
                FilterListRow(list: list)
            }
            Text(tab.kind.allowsPersistence
                 ? "Die Zahl ist eine Schätzung. Listen werden alle zwei Tage aktualisiert."
                 : "Pause gilt nur für diesen Tor-Tab und wird nicht gespeichert.")
                .font(Theme.font(11))
                .foregroundStyle(Theme.tertiaryLabel)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }
}

/// Rejects or accepts the page's cookie banner on request. Automatic answers only when the
/// user turns them on: for all sites, or rejecting on this one.
private struct CookieBannerSection: View {
    let tab: BrowserTab
    @AppStorage(CookieBanner.automaticKey) private var automatic = CookieBanner.Automatic.off
    @State private var result: (action: CookieBanner.Action, found: Bool)?
    @State private var isAlways = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(String(localized: "Cookie-Banner"))
            HStack(spacing: 8) {
                answerButton(.reject, String(localized: "Ablehnen"), symbol: "hand.raised")
                answerButton(.accept, String(localized: "Annehmen"), symbol: "checkmark")
            }
            if let result {
                Text(result.found
                     ? (result.action == .reject ? "Abgelehnt" : "Angenommen")
                     : "Kein Banner erkannt")
                    .font(Theme.font(11))
                    .foregroundStyle(result.found ? Theme.success : Theme.secondaryLabel)
            }
            HStack {
                Text("Automatisch").font(Theme.font(13))
                Spacer()
                Picker("Automatisch", selection: $automatic) {
                    Text("Aus").tag(CookieBanner.Automatic.off)
                    Text("Immer ablehnen").tag(CookieBanner.Automatic.reject)
                    Text("Immer annehmen").tag(CookieBanner.Automatic.accept)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()
            }
            // Rejecting a single site only adds something when not all sites are rejected anyway.
            if tab.kind.allowsPersistence && automatic != .reject {
                Toggle(isOn: Binding(
                    get: { isAlways },
                    set: { isAlways = $0; CookieBanner.setAlways($0, host: tab.url?.host()) }
                )) {
                    Text("Auf dieser Seite immer ablehnen").font(Theme.font(13))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(tab.url?.host() == nil)
            }
            Text(footnote)
                .font(Theme.font(11))
                .foregroundStyle(Theme.tertiaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { isAlways = CookieBanner.isAlways(tab.url?.host()) }
    }

    private var footnote: String {
        switch automatic {
        case .off: String(localized: "Ohne Klick passiert nichts. „Automatisch“ antwortet auf jeder Seite für dich.")
        case .reject: String(localized: "Margin wählt auf jeder Seite „nur notwendige“, sobald ein Banner erscheint.")
        case .accept: tab.kind.isTor
            ? String(localized: "Margin nimmt überall an, außer in Tor-Tabs: dort wird immer abgelehnt.")
            : String(localized: "Margin nimmt auf jeder Seite alle Cookies an, außer wo du „immer ablehnen“ eingeschaltet hast.")
        }
    }

    private func answerButton(_ action: CookieBanner.Action, _ title: String, symbol: String) -> some View {
        Button {
            Task { result = (action, await tab.answerCookieBanner(action)) }
        } label: {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(.bordered)
        .disabled(tab.url == nil)
    }
}

private struct FilterListRow: View {
    let list: ContentBlocker.ListStatus

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle()
                .fill(indicator)
                .frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            Text(list.name)
                .font(Theme.font(12, weight: .medium))
                .foregroundStyle(Theme.label)
            Spacer(minLength: 6)
            Text(detail)
                .font(Theme.font(11))
                .monospacedDigit()
                .foregroundStyle(isFailed ? Theme.warning : Theme.tertiaryLabel)
                .lineLimit(1)
        }
        .help(helpText)
    }

    private var isFailed: Bool {
        if case .failed = list.phase { return true }
        return false
    }

    private var indicator: Color {
        switch list.phase {
        case .loading: Theme.tertiaryLabel
        case .active: Theme.success
        case .failed: Theme.warning
        }
    }

    private var detail: String {
        switch list.phase {
        case .loading:
            return String(localized: "lädt …")
        case .active(let count):
            let rules = count.formatted(.number)
            guard let updated = list.updatedAt else { return rules }
            let age = updated.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
            return "\(rules) · \(age)"
        case .failed:
            return String(localized: "Fehler")
        }
    }

    private var helpText: String {
        if case .failed(let message) = list.phase { return message }
        return list.name
    }
}
