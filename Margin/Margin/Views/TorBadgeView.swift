import SwiftUI

/// Purple "Tor" capsule in a Tor tab's top bar, with the flag of the current exit country.
/// Opens the Tor settings: location (exit country), route of this tab, security level, HTTPS
/// state of this page and a new identity.
struct TorBadgeView: View {
    let tab: BrowserTab
    let state: BrowserState

    private var torService: any TorService { state.torService }

    @AppStorage(TorSecurityLevel.defaultsKey) private var level: TorSecurityLevel = .standard
    @State private var isShowingDetails = false
    @State private var isHovering = false

    var body: some View {
        Button {
            isShowingDetails.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: level == .safest ? "lock.shield.fill" : "lock.shield")
                    .font(.system(size: 12, weight: .semibold))
                Text("Tor")
                    .font(Theme.font(12, weight: .semibold))
                if let exit = exitCountry {
                    Text(TorExitCountry.flag(for: exit)).font(.system(size: 13))
                }
            }
            .foregroundStyle(Theme.tor)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(isHovering ? Theme.tor.opacity(0.22) : Theme.torFill))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(exitCountry.map { String(localized: "Tor-Einstellungen · Ausgang: \(TorExitCountry.name(for: $0))") }
              ?? String(localized: "Tor-Einstellungen"))
        .popover(isPresented: $isShowingDetails, arrowEdge: .bottom) {
            TorDetailsView(tab: tab, state: state)
        }
    }

    /// The country the tab's traffic leaves Tor in: from its last circuit, else the chosen one.
    private var exitCountry: String? {
        guard let key = tab.torEndpoint?.isolationKey else { return nil }
        if let route = torService.route(for: key) {
            return route.reachesOnionService ? nil : route.countries.last ?? nil
        }
        return tab.torEndpoint?.exitCountry
    }
}

private struct TorDetailsView: View {
    let tab: BrowserTab
    let state: BrowserState

    private var torService: any TorService { state.torService }

    @AppStorage(TorSecurityLevel.defaultsKey) private var level: TorSecurityLevel = .standard
    @State private var didRequestIdentity = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Theme.torFill).frame(width: 32, height: 32)
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.tor)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(isConnected ? "Mit Tor verbunden" : "Nicht verbunden")
                        .font(Theme.font(14, weight: .semibold))
                    Text("Eigene Verbindungswege, nichts wird gespeichert.")
                        .font(Theme.font(11))
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            TorLocationSection(tab: tab, state: state)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(String(localized: "Sicherheitsstufe"))
                ForEach(TorSecurityLevel.allCases) { option in
                    LevelRow(option: option, isSelected: option == level) {
                        guard option != level else { return }
                        level = option
                        // The level applies per navigation; reload so this page follows it.
                        if !tab.isBlank { tab.reload() }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(String(localized: "Verbindung"))
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: httpsSymbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(httpsIsSecure ? Theme.success : Theme.warning)
                    Text(httpsText)
                        .font(Theme.font(12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Tor-Tabs laden Adressen nur über HTTPS. Onion-Adressen sind durch Tor selbst verschlüsselt.")
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.tertiaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack(alignment: .center, spacing: 10) {
                Button {
                    Task {
                        try? await torService.requestNewIdentity()
                        didRequestIdentity = true
                    }
                } label: {
                    Label(didRequestIdentity ? "Neue Identität aktiv" : "Neue Identität",
                          systemImage: didRequestIdentity ? "checkmark" : "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)
                .disabled(!isConnected)
                Text("Gilt für neue Tor-Tabs.")
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.tertiaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 310)
        .tint(Theme.tor)
    }

    private var isConnected: Bool { torService.status.socksPort != nil }

    private var scheme: String? { tab.url?.scheme?.lowercased() }
    private var isOnion: Bool { tab.url?.host?.lowercased().hasSuffix(".onion") ?? false }
    private var httpsIsSecure: Bool { scheme == "https" || isOnion || tab.url == nil }

    private var httpsSymbol: String { httpsIsSecure ? "lock.fill" : "lock.open" }

    private var httpsText: String {
        guard let host = tab.url?.host else { return String(localized: "Noch keine Seite geladen.") }
        if isOnion { return String(localized: "Onion-Dienst, Ende-zu-Ende über Tor.") }
        if scheme == "https" {
            return tab.wasUpgradedToHTTPS
                ? String(localized: "\(host) · auf HTTPS umgestellt")
                : String(localized: "\(host) · HTTPS")
        }
        return String(localized: "\(host) · unverschlüsselt, von dir erlaubt")
    }
}

private struct LevelRow: View {
    let option: TorSecurityLevel
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle()
                        .strokeBorder(isSelected ? Theme.tor : Theme.tertiaryLabel, lineWidth: isSelected ? 4.5 : 1)
                        .frame(width: 14, height: 14)
                }
                .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(Theme.font(13, weight: .medium))
                        .foregroundStyle(Theme.label)
                    Text(option.detail)
                        .font(Theme.font(11))
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Exit country picker (like a VPN location) and the route of this tab's current circuit.
private struct TorLocationSection: View {
    let tab: BrowserTab
    let state: BrowserState

    private var torService: any TorService { state.torService }
    private var selected: String? { tab.torEndpoint?.exitCountry }
    private var key: String? { tab.torEndpoint?.isolationKey }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(String(localized: "Standort"))

            Menu {
                Button(TorExitCountry.label(for: nil)) { choose(nil) }
                Divider()
                ForEach(countries, id: \.code) { country in
                    Button("\(TorExitCountry.label(for: country.code)) · \(country.exits)") {
                        choose(country.code)
                    }
                }
            } label: {
                HStack {
                    Text(TorExitCountry.label(for: selected))
                        .font(Theme.font(13, weight: .medium))
                        .foregroundStyle(Theme.label)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.fieldFill))
                .contentShape(RoundedRectangle(cornerRadius: Theme.controlRadius))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .disabled(countries.isEmpty)
            .accessibilityLabel(String(localized: "Standort wählen"))

            routeView

            Text(countries.isEmpty
                 ? "Die Länderliste lädt, sobald Tor das aktuelle Verzeichnis hat."
                 : "\(countries.count) Länder mit Ausgängen, laufend aus dem aktuellen Tor-Verzeichnis. Ein Wechsel lädt die Seite mit neuen Verbindungswegen neu.")
                .font(Theme.font(11))
                .foregroundStyle(Theme.tertiaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var routeView: some View {
        if let key, let error = torService.connectionError(for: key), torService.route(for: key) == nil {
            Text(selected.map { String(localized: "Kein Ausgang in \(TorExitCountry.name(for: $0)) erreichbar. Wähle ein anderes Land oder Automatisch.") }
                 ?? String(localized: "Verbindung fehlgeschlagen: \(error)"))
                .font(Theme.font(12))
                .foregroundStyle(Theme.warning)
                .fixedSize(horizontal: false, vertical: true)
        } else if let key, let route = torService.route(for: key) {
            let all = hops(of: route)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(all.enumerated()), id: \.offset) { index, hop in
                    HStack(spacing: 10) {
                        // Dots joined by a line: the path the tab's traffic takes.
                        ZStack {
                            if index > 0 {
                                Rectangle().fill(Theme.tor.opacity(0.35)).frame(width: 2, height: 11)
                                    .offset(y: -6)
                            }
                            if index < all.count - 1 {
                                Rectangle().fill(Theme.tor.opacity(0.35)).frame(width: 2, height: 11)
                                    .offset(y: 6)
                            }
                            Circle()
                                .fill(index == all.count - 1 ? Theme.tor : Theme.page)
                                .overlay(Circle().strokeBorder(Theme.tor, lineWidth: 1.5))
                                .frame(width: 8, height: 8)
                        }
                        .frame(width: 10, height: 22)
                        Text(hop.place)
                            .font(Theme.font(12, weight: index == all.count - 1 ? .medium : .regular))
                            .foregroundStyle(Theme.label)
                        Spacer(minLength: 4)
                        Text(hop.role)
                            .font(Theme.font(11))
                            .foregroundStyle(Theme.tertiaryLabel)
                    }
                }
            }
        } else {
            Text("Die Route steht fest, sobald dieser Tab eine Seite lädt.")
                .font(Theme.font(12))
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private struct Hop {
        let role: String
        let place: String
    }

    private func hops(of route: TorRoute) -> [Hop] {
        let places = route.countries.map { code in
            code.map { TorExitCountry.label(for: $0) } ?? String(localized: "Unbekannt")
        }
        var result: [Hop] = []
        for (index, place) in places.enumerated() {
            let role: String
            if index == 0 {
                role = String(localized: "Eingang")
            } else if index == places.count - 1, !route.reachesOnionService {
                role = String(localized: "Ausgang")
            } else {
                role = String(localized: "Mitte")
            }
            result.append(Hop(role: role, place: place))
        }
        if route.reachesOnionService {
            result.append(Hop(role: String(localized: "Ziel"), place: String(localized: "Onion-Dienst")))
        }
        return result
    }

    private var countries: [(code: String, exits: Int)] {
        torService.exitCountries
            .map { (code: $0.key, exits: $0.value) }
            .sorted { TorExitCountry.name(for: $0.code).localizedCompare(TorExitCountry.name(for: $1.code)) == .orderedAscending }
    }

    private func choose(_ country: String?) {
        state.changeExitCountry(of: tab, to: country)
    }
}
