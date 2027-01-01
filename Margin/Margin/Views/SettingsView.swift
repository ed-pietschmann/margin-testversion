import SwiftUI
import WebKit

/// Margin's settings, shown inside the browser window in place of the page (⌘, or the gear
/// in the sidebar): categories on the left, the switches on the right, Esc closes.
/// Every switch here also lives where it is used (menus, popovers); this view collects them.
struct SettingsView: View {
    let state: BrowserState

    enum Pane: String, CaseIterable, Identifiable {
        case general, search, privacy, media, tabs, ads
        var id: String { rawValue }

        static var available: [Pane] { allCases.filter { $0 != .ads || MarginAds.isAvailable } }

        var title: String {
            switch self {
            case .general: String(localized: "Allgemein")
            case .search: String(localized: "Suche")
            case .privacy: String(localized: "Datenschutz")
            case .media: String(localized: "Video und Ton")
            case .tabs: String(localized: "Tabs")
            case .ads: String(localized: "Werbung")
            }
        }

        var symbol: String {
            switch self {
            case .general: "circle.lefthalf.filled"
            case .search: "magnifyingglass"
            case .privacy: "hand.raised"
            case .media: "play.rectangle"
            case .tabs: "moon.zzz"
            case .ads: "rectangle.righthalf.inset.filled"
            }
        }
    }

    @AppStorage("Settings.pane") private var storedPane = Pane.general

    /// The pane last open, unless this build does not have it.
    private var pane: Pane { Pane.available.contains(storedPane) ? storedPane : .general }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Einstellungen")
                    .font(Theme.font(17, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                ForEach(Pane.available) { item in
                    PaneButton(pane: item, isSelected: item == pane) { storedPane = item }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 20)
            .frame(width: 210)

            Rectangle().fill(Theme.separator).frame(width: 1)

            paneContent
                .scrollContentBackground(.hidden)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) {
                    Button { state.showsSettings = false } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(ChromeButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .help(String(localized: "Schließen (Esc)"))
                    .accessibilityLabel(String(localized: "Einstellungen schließen"))
                    .padding(12)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
    }

    @ViewBuilder
    private var paneContent: some View {
        switch pane {
        case .general: GeneralPane(state: state)
        case .search: SearchPane()
        case .privacy: PrivacyPane()
        case .media: MediaPane()
        case .tabs: TabsPane()
        case .ads: AdsPane()
        }
    }
}

private struct PaneButton: View {
    let pane: SettingsView.Pane
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.accent : Theme.secondaryLabel)
                    .frame(width: 18)
                Text(pane.title)
                    .font(Theme.font(13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(Theme.label)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .fill(isSelected ? Theme.raisedFill : isHovering ? Theme.raisedFill.opacity(0.5) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// Explanation under a settings row, in plain words.
private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

private struct GeneralPane: View {
    let state: BrowserState
    @AppStorage(AppearanceMode.key) private var appearance = AppearanceMode.system
    @AppStorage(TranslationMode.key) private var translation = TranslationMode.button

    var body: some View {
        Form {
            Section {
                DefaultBrowserRow()
            } header: {
                Text("Standardbrowser")
            } footer: {
                Note("Links aus anderen Apps öffnen sich dann in Margin.")
            }

            Section {
                Picker("Darstellung", selection: $appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Darstellung")
            } footer: {
                Note(appearance.detail)
            }

            Section {
                Picker("Übersetzen", selection: $translation) {
                    ForEach(TranslationMode.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!canTranslate)

                Toggle("Online übersetzen (schnell)", isOn: $online)
                Note(online
                     ? "Der Seitentext geht an Google, wie bei Chrome: sofort, ohne Download, ohne Konto. Fällt Google aus, übersetzt Margin auf dem Mac, wenn die Sprache dort geladen ist. Inkognito- und Tor-Tabs übersetzen nie online."
                     : "Margin übersetzt nur auf dem Mac: privat, aber bei langen Seiten langsam. Bei einer neuen Sprache lädt macOS einmal das Sprachpaket.")

                if TranslationMode.isSupported {
                    LabeledContent("Sprachpakete auf dem Mac") {
                        Button("Verwalten …") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    Note("Gebraucht für Inkognito- und Tor-Tabs und wenn „Online übersetzen“ aus ist. Jede Sprache lädt macOS nur einmal, für alle Apps.")
                }
            } header: {
                Text("Seiten übersetzen")
            } footer: {
                Note(translationNote)
            }

            Section {
                LabeledContent("Gemerkte Zoomstufen") {
                    HStack {
                        Text(zoomSites == 1 ? "1 Seite" : "\(zoomSites) Seiten").monospacedDigit().foregroundStyle(.secondary)
                        Button("Alle auf 100 %") {
                            SiteZoom.removeAll()
                            zoomSites = 0
                        }
                        .disabled(zoomSites == 0)
                    }
                }
            } header: {
                Text("Zoom")
            } footer: {
                Note("Margin merkt sich die Größe pro Seite. Ändern kannst du sie über das Schloss im Adressfeld, mit ⌘+ und ⌘− oder durch Aufziehen auf dem Trackpad.")
            }

            Section {
                LabeledContent("Version", value: AboutMargin.version)
                LabeledContent("Einführung") {
                    Button("Noch einmal zeigen") { state.showsWelcome = true }
                }
                LabeledContent("Quellcode") {
                    Button("Auf GitHub ansehen") {
                        state.showsSettings = false
                        state.newTab(url: AboutMargin.sourceURL)
                    }
                }
                LabeledContent("Lizenzen") {
                    Button("Anzeigen") { AboutMargin.openLicenses() }
                }
            } header: {
                Text("Über Margin")
            }
        }
        .formStyle(.grouped)
    }

    @AppStorage(OnlineTranslator.key) private var online = true
    @State private var zoomSites = SiteZoom.count

    private var canTranslate: Bool { TranslationMode.isSupported || online }

    private var translationNote: String {
        guard canTranslate else {
            return String(localized: "Auf dem Mac übersetzen braucht macOS 15 oder neuer. Schalte die Online-Übersetzung ein.")
        }
        switch translation {
        case .off: return String(localized: "Margin bietet keine Übersetzung an.")
        case .button: return String(localized: "Ist eine Seite in einer anderen Sprache, erscheint oben ein Übersetzen-Knopf (⌃⌘T).")
        case .automatic: return String(localized: "Fremdsprachige Seiten werden sofort übersetzt. Der Knopf oben holt das Original zurück.")
        }
    }
}

// MARK: - Search

private struct SearchPane: View {
    @AppStorage(SearchEngine.key) private var engine = SearchEngine.duckDuckGo
    @AppStorage(SearchEngine.customTemplateKey) private var customTemplate = ""

    var body: some View {
        Form {
            Section {
                Picker("Suchmaschine", selection: $engine) {
                    ForEach(SearchEngine.allCases) { engine in
                        Text(engine == .custom ? String(localized: "Eigene Such-Adresse") : engine.name)
                            .tag(engine)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()

                if engine == .custom {
                    TextField("Such-Adresse", text: $customTemplate,
                              prompt: Text("https://suche.example.org/?q=%s"))
                        .autocorrectionDisabled()
                    customStatus
                }
            } header: {
                Text("Standard-Suchmaschine")
            } footer: {
                Note("Gilt für alles, was du ins Adressfeld oder auf der Startseite tippst und keine Adresse ist, auch in Inkognito- und Tor-Tabs.")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var customStatus: some View {
        if customTemplate.isEmpty {
            Note("Kopiere die Adresse einer Suche und setze %s an die Stelle der Suchbegriffe.")
        } else if SearchEngine.isValid(template: customTemplate) {
            Label("Sucht mit \(SearchEngine.customHost ?? "")", systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.green)
        } else {
            Label("Braucht http(s):// und %s für die Suchbegriffe. Bis dahin sucht Margin mit DuckDuckGo.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        }
    }
}

// MARK: - Privacy and security

private struct PrivacyPane: View {
    @AppStorage(SecurityPreferences.httpsOnlyKey) private var httpsOnly = SecurityPreferences.httpsOnlyDefault
    @AppStorage(CookieBanner.automaticKey) private var cookieAutomatic = CookieBanner.Automatic.off
    @AppStorage(TorSecurityLevel.defaultsKey) private var torLevel: TorSecurityLevel = .standard
    @AppStorage(PrivacyPreferences.stripTrackingKey) private var stripTracking = true
    @AppStorage(PrivacyPreferences.globalPrivacyControlKey) private var gpc = true
    @State private var hiddenSites = HiddenElements.siteCount

    @State private var alwaysRejectCount = CookieBanner.alwaysRejectHosts.count
    @State private var isConfirmingDataRemoval = false
    @State private var dataRemoved = false
    private let recents = RecentVisits.shared
    private let stats = ProtectionStats.shared

    var body: some View {
        Form {
            Section {
                LabeledContent("Tracker und Werbung") {
                    Label("Immer blockiert", systemImage: "checkmark.shield.fill")
                        .foregroundStyle(.green)
                }
                Toggle("Vor unverschlüsselten Seiten warnen", isOn: $httpsOnly)
                Note("Margin versucht zuerst HTTPS. Gibt es das nicht, warnt eine Seite, und du kannst sie trotzdem öffnen. Gesperrt wird nichts. Tor-Tabs warnen immer, Onion-Seiten und Geräte im Heimnetz nie.")
                Toggle("Tracking-Anhänge aus Links entfernen", isOn: $stripTracking)
                Note("Werbenetze hängen Kennungen wie utm_, fbclid oder gclid an Links, um dich seitenübergreifend zu erkennen. Margin öffnet den Link ohne sie.")
                Toggle("Seiten mitteilen: meine Daten nicht weitergeben", isOn: $gpc)
                Note("Sendet das Signal „Global Privacy Control“. In der EU und in Kalifornien müssen Seiten es beachten, andere können. Gilt für neue Tabs.")
            } header: {
                Text("Schutz")
            }

            Section {
                Picker("Automatisch", selection: $cookieAutomatic) {
                    Text("Aus (nur auf Klick)").tag(CookieBanner.Automatic.off)
                    Text("Immer ablehnen").tag(CookieBanner.Automatic.reject)
                    Text("Immer annehmen").tag(CookieBanner.Automatic.accept)
                }
                if alwaysRejectCount > 0 {
                    LabeledContent("Seiten mit „immer ablehnen“") {
                        HStack {
                            Text("\(alwaysRejectCount)").monospacedDigit()
                            Button("Liste leeren") {
                                CookieBanner.alwaysRejectHosts = []
                                alwaysRejectCount = 0
                            }
                        }
                    }
                }
            } header: {
                Text("Cookie-Banner")
            } footer: {
                Note("Tor-Tabs nehmen nie von selbst an, dort wird automatisch abgelehnt.")
            }

            Section {
                Picker("Sicherheitsstufe", selection: $torLevel) {
                    ForEach(TorSecurityLevel.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Note(torLevel.detail)
            } header: {
                Text("Tor-Tabs")
            }

            Section {
                LabeledContent("Zuletzt besucht") {
                    Button("Leeren") { recents.removeAll() }
                        .disabled(recents.items.isEmpty)
                }
                LabeledContent("Schutz-Bilanz") {
                    HStack {
                        Text("\(stats.blockedTotal.formatted()) blockiert").monospacedDigit().foregroundStyle(.secondary)
                        Button("Zurücksetzen") { stats.reset() }
                            .disabled(stats.blockedTotal == 0)
                    }
                }
                LabeledContent("Ausgeblendete Elemente") {
                    HStack {
                        Text(hiddenSites == 1 ? "auf 1 Seite" : "auf \(hiddenSites) Seiten")
                            .monospacedDigit().foregroundStyle(.secondary)
                        Button("Alle wieder zeigen") {
                            HiddenElements.removeEverything()
                            hiddenSites = 0
                        }
                        .disabled(hiddenSites == 0)
                    }
                }
                LabeledContent("Cookies und Website-Daten") {
                    HStack {
                        if dataRemoved { Text("Gelöscht").foregroundStyle(.secondary) }
                        Button("Löschen …") { isConfirmingDataRemoval = true }
                    }
                }
            } header: {
                Text("Daten auf diesem Mac")
            } footer: {
                Note("Inkognito- und Tor-Tabs speichern ohnehin nichts.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Alle Cookies und Website-Daten löschen?", isPresented: $isConfirmingDataRemoval) {
            Button("Löschen", role: .destructive) { removeWebsiteData() }
        } message: {
            Text("Du wirst auf allen Seiten abgemeldet. Favoriten, Verlauf und Einstellungen bleiben.")
        }
    }

    private func removeWebsiteData() {
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
            dataRemoved = true
        }
    }
}

// MARK: - Ads

private struct AdsPane: View {
    @Bindable private var ads = MarginAds.shared
    @State private var topics = MarginAds.shared.topics

    var body: some View {
        Form {
            Section {
                Picker("Anzeigen zeigen", selection: $ads.placement) {
                    ForEach(AdPlacement.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Wo Margin Werbung zeigt")
            } footer: {
                Note(ads.isEnabled
                     ? "Margin-Anzeigen verfolgen dich nicht und erscheinen nie in Inkognito- und Tor-Tabs."
                     : "Margin zeigt keine Anzeigen. Du sammelst dann auch keine Punkte.")
            }

            if ads.isEnabled {
                Section {
                    TopicGrid(selection: $topics)
                        .onChange(of: topics) { ads.setTopics(topics) }
                } header: {
                    Text("Themen")
                } footer: {
                    Note(topics.isEmpty
                         ? "Mit Themen gibt es \(MarginAds.topicPoints) statt \(MarginAds.basePoints) Punkte je Anzeige. Abgeglichen wird nur auf diesem Mac."
                         : "\(MarginAds.topicPoints) Punkte je Anzeige. Abgeglichen wird nur auf diesem Mac.")
                }
            }

            Section {
                LabeledContent("Punkte", value: ads.points.formatted())
                LabeledContent("Gesehene Anzeigen", value: ads.views.formatted())
            } header: {
                Text("Verdienst")
            } footer: {
                Note("Die Auszahlung kommt später. Was ein Punkt wert ist, steht noch nicht fest.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Video and sound

private struct MediaPane: View {
    @AppStorage(AutoplayPolicy.key) private var autoplay = AutoplayPolicy.muted
    @AppStorage(MediaPreferences.autoPictureInPictureKey) private var autoPiP = true

    var body: some View {
        Form {
            Section {
                Picker("Automatisch abspielen", selection: $autoplay) {
                    ForEach(AutoplayPolicy.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Videos automatisch abspielen")
            } footer: {
                Note("„Nur ohne Ton“ lässt stumme Vorschauen laufen, alles mit Ton startet erst auf deinen Klick. Gilt für neue Tabs.")
            }

            Section {
                Toggle("Video beim Tabwechsel schwebend weiterspielen", isOn: $autoPiP)
                Note("Wechselst du weg von einem laufenden Video, schwebt es in einem kleinen Fenster über allen Apps weiter. Zurück im Tab kehrt es in die Seite zurück.")
            } header: {
                Text("Bild-in-Bild")
            } footer: {
                Note("Läuft in einem anderen Tab etwas, zeigt die Seitenleiste unten Pause und Bild-in-Bild dafür.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tabs

private struct TabsPane: View {
    @AppStorage(BrowserState.sleepAfterKey) private var sleepAfterMinutes = 30

    var body: some View {
        Form {
            Section {
                Picker("Schlafen legen", selection: $sleepAfterMinutes) {
                    Text("Nie").tag(0)
                    Text("Nach 15 Minuten").tag(15)
                    Text("Nach 30 Minuten").tag(30)
                    Text("Nach 1 Stunde").tag(60)
                    Text("Nach 4 Stunden").tag(240)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Unbenutzte Tabs automatisch schlafen legen")
            } footer: {
                Note("Schlafende Tabs geben Speicher frei und wachen beim Anklicken wieder auf. Von Hand geht es mit dem Mond-Symbol am Tab.")
            }
        }
        .formStyle(.grouped)
    }
}
