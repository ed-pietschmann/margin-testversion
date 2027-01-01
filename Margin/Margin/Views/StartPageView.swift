import SwiftUI

/// Native page for empty tabs, no web content and no network requests. One object: a large
/// search field with a card hanging from it, holding favorites, recent pages and today's
/// protection tally. Private tabs get the field and one line saying what kind of tab it is.
struct StartPageView: View {
    let tab: BrowserTab
    let state: BrowserState

    @State private var text = ""
    @FocusState private var isFocused: Bool

    private let favorites = Favorites.shared
    private let recents = RecentVisits.shared
    private let stats = ProtectionStats.shared
    private let ads = MarginAds.shared

    private static let maxWidth: CGFloat = 640
    private static let radius: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    StartWordmark()
                    hub
                    if tab.kind.isPrivate { privateNote }
                    if tab.kind.allowsMarginAds && ads.placement.includesStartPage {
                        adRow
                    }
                }
                .frame(width: min(Self.maxWidth, proxy.size.width - 48))
                .frame(maxWidth: .infinity)
                // The field sits a little above a third of the way down: high enough that the
                // card hangs in view, low enough to read as the centre of the page.
                .padding(.top, max(32, proxy.size.height * 0.2))
                .padding(.bottom, 32)
            }
            .scrollIndicators(.automatic)
        }
        .background(Theme.page)
        .onAppear(perform: focusSoon)
        .onChange(of: tab.id) { focusSoon() }
    }

    // MARK: The hub

    private var hub: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        return VStack(spacing: 0) {
            field
            if !tab.kind.isPrivate {
                if !favoriteItems.isEmpty {
                    Divider().opacity(0.6)
                    favoriteRow
                }
                if !recentItems.isEmpty {
                    Divider().opacity(0.6).padding(.horizontal, 20)
                    recentList
                }
                tally
            }
        }
        .background(shape.fill(Theme.raisedCard))
        .clipShape(shape)
        .overlay(shape.strokeBorder(isFocused ? Theme.accent.opacity(0.55) : Theme.separator.opacity(0.5),
                                    lineWidth: isFocused ? 1.5 : 0.5))
        // Focusing the field lifts the whole object, so field and card read as one thing.
        .shadow(color: .black.opacity(isFocused ? 0.13 : 0.07), radius: isFocused ? 22 : 14, y: isFocused ? 10 : 5)
        .animation(.easeOut(duration: 0.18), value: isFocused)
    }

    private var field: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(isFocused ? Theme.accent : Theme.secondaryLabel)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.tertiaryLabel))
                .textFieldStyle(.plain)
                .font(Theme.font(18))
                .foregroundStyle(Theme.label)
                .focused($isFocused)
                .autocorrectionDisabled()
                .onSubmit(submit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.tertiaryLabel)
                .accessibilityLabel(String(localized: "Eingabe löschen"))
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 60)
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }

    private var prompt: String {
        let name = SearchEngine.currentName
        return tab.kind.isPrivate
            ? String(localized: "Privat mit \(name) suchen oder Adresse eingeben")
            : String(localized: "Mit \(name) suchen oder Adresse eingeben")
    }

    // MARK: Favorites

    private var favoriteItems: [Favorites.Item] { Array(favorites.items.prefix(8)) }

    private var favoriteRow: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(favoriteItems) { item in
                StartTile(item: item) { open(item) } onRemove: {
                    withAnimation(.easeOut(duration: 0.2)) { favorites.remove(item) }
                }
                .frame(maxWidth: .infinity)
            }
            // Keep tiles at the same width however many there are.
            ForEach(favoriteItems.count..<8, id: \.self) { _ in
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
    }

    // MARK: Recent pages

    private var recentItems: [RecentVisits.Visit] { Array(recents.items.prefix(4)) }

    private var recentList: some View {
        VStack(spacing: 0) {
            ForEach(recentItems) { visit in
                RecentRow(visit: visit) { tab.load(visit.url) } onRemove: {
                    withAnimation(.easeOut(duration: 0.2)) { recents.remove(visit) }
                } onClear: {
                    withAnimation(.easeOut(duration: 0.2)) { recents.removeAll() }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }

    // MARK: Tally

    private var tally: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 13))
                .foregroundStyle(Theme.success)
            tallyText
                .font(Theme.font(13))
                .foregroundStyle(Theme.secondaryLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 8)
            if stats.blockedTotal > 0 {
                Text("\(stats.blockedTotal.formatted()) insgesamt")
                    .font(Theme.font(12))
                    .monospacedDigit()
                    .foregroundStyle(Theme.tertiaryLabel)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 44)
        .background(Theme.fieldFill.opacity(0.6))
        .overlay(alignment: .top) { Divider().opacity(0.6) }
        .accessibilityElement(children: .combine)
    }

    private var tallyText: Text {
        if stats.blockedToday == 0 {
            return Text("Schutz aktiv. Heute noch nichts zu blockieren.")
        }
        let blocked = Text(stats.blockedToday.formatted()).foregroundStyle(Theme.label).fontWeight(.semibold)
        var line = Text("Heute \(blocked) Tracker und Werbung blockiert")
        if stats.bannersToday > 0 {
            let banners = Text(stats.bannersToday.formatted()).foregroundStyle(Theme.label).fontWeight(.semibold)
            line = line + Text(" · \(banners) Cookie-Banner abgelehnt")
        }
        return line.monospacedDigit()
    }

    // MARK: Ad

    /// Margin's ad on the start page: one quiet row below the hub, never part of it.
    private var adRow: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        return AdCardView(style: .row)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(shape.fill(Theme.fieldFill.opacity(0.5)))
            .overlay(shape.strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
            .padding(.top, 6)
    }

    // MARK: Private tabs

    private var privateNote: some View {
        let tint = Theme.tint(for: tab.kind) ?? Theme.secondaryLabel
        return HStack(spacing: 8) {
            Image(systemName: tab.kind.isTor ? "lock.shield.fill" : "eye.slash.fill")
                .foregroundStyle(tint)
            Text(tab.kind.isTor
                 ? "Tor-Tab: Seiten sehen deine Adresse nicht. Nichts wird gespeichert."
                 : "Inkognito: Verlauf und Cookies verschwinden mit dem Tab.")
                .foregroundStyle(Theme.secondaryLabel)
        }
        .font(Theme.font(13))
    }

    // MARK: Actions

    private func submit() {
        guard let url = AddressResolver.resolve(text) else { return }
        text = ""
        tab.load(url)
    }

    private func open(_ item: Favorites.Item) {
        if tab.kind == .standard, !state.tabs.contains(where: { $0 !== tab && $0.kind == .standard && $0.url?.host()?.lowercased() == item.host }) {
            tab.load(item.url)
        } else {
            state.open(item)
        }
    }

    /// The new tab's field takes the keyboard; the web view below would otherwise keep it.
    private func focusSoon() {
        DispatchQueue.main.async { isFocused = true }
    }
}

/// A favorite on the start page: the site's icon on a soft square, its name below.
private struct StartTile: View {
    let item: Favorites.Item
    let onOpen: () -> Void
    let onRemove: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 7) {
                icon
                    .frame(width: 26, height: 26)
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(isHovering ? Theme.pressedFill : Theme.fieldFill))
                Text(name)
                    .font(Theme.font(11))
                    .foregroundStyle(isHovering ? Theme.label : Theme.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 68)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(item.title)
        .accessibilityLabel(item.title)
        .contextMenu {
            Button("Öffnen", action: onOpen)
            Divider()
            Button("Aus Favoriten entfernen", action: onRemove)
        }
    }

    /// Short name: the host without "www." and the top-level domain.
    private var name: String {
        guard var host = item.host else { return item.title }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let parts = host.split(separator: ".")
        return parts.count >= 2 ? String(parts[parts.count - 2]).capitalized : host
    }

    @ViewBuilder
    private var icon: some View {
        if let image = item.icon.flatMap(NSImage.init(data:)) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Text(String(name.prefix(1)).uppercased())
                .font(Theme.font(17, weight: .semibold))
                .foregroundStyle(Theme.secondaryLabel)
        }
    }
}

/// A recently visited page: icon, title, host and how long ago.
private struct RecentRow: View {
    let visit: RecentVisits.Visit
    let onOpen: () -> Void
    let onRemove: () -> Void
    let onClear: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                icon.frame(width: 16, height: 16)
                Text(visit.title.isEmpty ? (visit.host ?? visit.url.absoluteString) : visit.title)
                    .font(Theme.font(14))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let host = visit.host {
                    Text(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
                        .font(Theme.font(12))
                        .foregroundStyle(Theme.tertiaryLabel)
                        .lineLimit(1)
                        .layoutPriority(-1)
                }
                Spacer(minLength: 12)
                Text(visit.date, format: .relative(presentation: .named))
                    .font(Theme.font(12))
                    .monospacedDigit()
                    .foregroundStyle(Theme.tertiaryLabel)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovering ? Theme.hoverFill : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(visit.url.absoluteString)
        .contextMenu {
            Button("Öffnen", action: onOpen)
            Divider()
            Button("Aus „Zuletzt besucht“ entfernen", action: onRemove)
            Button("„Zuletzt besucht“ leeren", action: onClear)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let image = visit.icon.flatMap(NSImage.init(data:)) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        } else {
            Image(systemName: "globe")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiaryLabel)
        }
    }
}

/// Shown over the web view when a page cannot be reached.
struct LoadErrorView: View {
    let error: BrowserTab.LoadError
    let onRetry: () -> Void
    /// Offered only when `error.insecureFallback` is set (no HTTPS available).
    var onLoadInsecurely: (URL) -> Void = { _ in }

    private var isHTTPSOnly: Bool { error.insecureFallback != nil }

    var body: some View {
        ZStack {
            Theme.page

            VStack(spacing: 0) {
                Image(systemName: isHTTPSOnly ? "lock.trianglebadge.exclamationmark" : "wifi.exclamationmark")
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(isHTTPSOnly ? Theme.warning : Theme.tertiaryLabel)
                    .symbolRenderingMode(.hierarchical)
                    .padding(.bottom, 18)

                Text(isHTTPSOnly ? "Keine sichere Verbindung" : "Seite nicht erreichbar")
                    .font(Theme.font(22, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .padding(.bottom, 6)

                if let host = error.url?.host() {
                    Text(host)
                        .font(Theme.font(13, weight: .medium))
                        .foregroundStyle(Theme.secondaryLabel)
                        .padding(.bottom, 10)
                }

                Text(error.message)
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 12) {
                    if let fallback = error.insecureFallback {
                        Button("Trotzdem öffnen") { onLoadInsecurely(fallback) }
                            .buttonStyle(.bordered)
                            .help(String(localized: "Nur für diese Adresse in diesem Tab. Unterwegs kann jemand den Inhalt mitlesen."))
                    }
                    Button("Erneut versuchen", action: onRetry)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
                .padding(.top, 24)
            }
            .padding(40)
            .offset(y: -24)
        }
    }
}

/// Brand lockup above the start page, after the Pilcr brand system: the Margin mark, the
/// product name, and "von Pilcr" as a small mono label underneath (endorsement rule).
private struct StartWordmark: View {
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            MarginMark(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Margin")
                    .font(.custom("Helvetica Neue", size: 19).weight(.semibold))
                    .foregroundStyle(Theme.label)
                Text("VON PILCR")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(Theme.tertiaryLabel)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "Margin von Pilcr"))
    }
}
