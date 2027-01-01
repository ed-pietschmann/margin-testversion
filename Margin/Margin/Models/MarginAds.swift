import AppKit
import Observation
import SwiftUI

/// A subject area the user can say they care about. Ads are picked by these, on this Mac only.
enum AdTopic: String, CaseIterable, Codable, Identifiable {
    case technik, reisen, sport, essen, mode, finanzen, spiele, gesundheit, wohnen, bildung, kultur, mobilitaet

    var id: String { rawValue }

    var name: String {
        switch self {
        case .technik: String(localized: "Technik")
        case .reisen: String(localized: "Reisen")
        case .sport: String(localized: "Sport")
        case .essen: String(localized: "Essen & Trinken")
        case .mode: String(localized: "Mode")
        case .finanzen: String(localized: "Finanzen")
        case .spiele: String(localized: "Spiele")
        case .gesundheit: String(localized: "Gesundheit")
        case .wohnen: String(localized: "Wohnen & Garten")
        case .bildung: String(localized: "Bildung")
        case .kultur: String(localized: "Kultur & Musik")
        case .mobilitaet: String(localized: "Auto & Mobilität")
        }
    }

    var symbol: String {
        switch self {
        case .technik: "laptopcomputer"
        case .reisen: "airplane"
        case .sport: "figure.run"
        case .essen: "fork.knife"
        case .mode: "tshirt"
        case .finanzen: "eurosign.circle"
        case .spiele: "gamecontroller"
        case .gesundheit: "heart"
        case .wohnen: "house"
        case .bildung: "book"
        case .kultur: "music.note"
        case .mobilitaet: "bicycle"
        }
    }

    /// Never purple: purple means Tor.
    var color: Color {
        switch self {
        case .technik: Color(nsColor: .systemBlue)
        case .reisen: Color(nsColor: .systemTeal)
        case .sport: Color(nsColor: .systemOrange)
        case .essen: Color(nsColor: .systemRed)
        case .mode: Color(nsColor: .systemPink)
        case .finanzen: Color(nsColor: .systemGreen)
        case .spiele: Color(nsColor: .systemIndigo)
        case .gesundheit: Color(nsColor: .systemRed)
        case .wohnen: Color(nsColor: .systemBrown)
        case .bildung: Color(nsColor: .systemYellow)
        case .kultur: Color(nsColor: .systemCyan)
        case .mobilitaet: Color(nsColor: .systemMint)
        }
    }
}

/// One ad. Until Margin has its own ad server, all ads are built-in examples from made-up
/// advertisers, marked as such, and lead nowhere.
struct MarginAd: Identifiable, Equatable {
    let id: String
    let topic: AdTopic
    let advertiser: String
    let headline: String
    let body: String
    /// Where the ad leads. `nil` for examples.
    var url: URL?

    var isExample: Bool { url == nil }
}

/// Where Margin shows its ads.
enum AdPlacement: String, CaseIterable, Identifiable {
    case sidebar, startPage, both
    /// No ads anywhere, and no points.
    case none
    var id: String { rawValue }

    var name: String {
        switch self {
        case .sidebar: String(localized: "Margin-Fläche rechts")
        case .startPage: String(localized: "Startseite")
        case .both: String(localized: "Margin-Fläche und Startseite")
        case .none: String(localized: "Keine Werbung")
        }
    }

    var includesSidebar: Bool { self == .sidebar || self == .both }
    var includesStartPage: Bool { self == .startPage || self == .both }
}

/// Margin's own ads: which ad is showing, which topics the user picked, and the points they
/// earned. Everything stays on this Mac; nothing about the user is sent anywhere.
///
/// An ad counts as seen after it was on screen for a second while Margin was the active app,
/// once per ad, at most `hourlyLimit` times an hour. Picking topics raises the points per ad.
@Observable
final class MarginAds {
    static let shared = MarginAds()

    /// Ads are off for the launch. While false nothing ad-related shows or counts anywhere, and a
    /// placement chosen earlier stays saved for when they come back.
    static let isAvailable = false

    static let basePoints = 4
    static let topicPoints = 5
    static let hourlyLimit = 20
    /// Seconds an ad stays before the next one.
    private static let rotation = 45

    private enum Key {
        static let topics = "Ads.topics"
        static let answered = "Ads.topicsAnswered"
        static let placement = "Ads.placement"
        static let points = "Ads.points"
        static let views = "Ads.views"
        static let recentViews = "Ads.recentViews"
    }

    // MARK: Preferences

    private(set) var topics: Set<AdTopic>
    /// The user chose topics or skipped the question; until then Margin asks once.
    private(set) var hasAnsweredTopics: Bool
    var placement: AdPlacement {
        didSet { UserDefaults.standard.set(placement.rawValue, forKey: Key.placement) }
    }

    /// Opens the topic sheet again, e.g. from "Themen wählen" in the Margin surface.
    var isChoosingTopics = false

    var isEnabled: Bool { placement != .none }

    /// The topic sheet shows on first use and whenever the user asks for it, never with ads off.
    var showsTopicSheet: Bool {
        get { isEnabled && (!hasAnsweredTopics || isChoosingTopics) }
        set { if !newValue { isChoosingTopics = false } }
    }

    var pointsPerAd: Int { topics.isEmpty ? Self.basePoints : Self.topicPoints }

    // MARK: Earnings

    private(set) var points: Int
    private(set) var views: Int

    // MARK: Current ad

    private(set) var current: MarginAd
    /// Why `current` was picked, for "Warum diese Anzeige?".
    private(set) var reason: String = ""
    /// Views that show the current ad right now. The ad only counts while one is on screen.
    private var viewers = 0
    private var shownSeconds = 0
    private var currentCounted = false
    private var recentViews: [Date]
    @ObservationIgnored private var timer: Timer?

    private init() {
        let defaults = UserDefaults.standard
        topics = Set((defaults.stringArray(forKey: Key.topics) ?? []).compactMap(AdTopic.init(rawValue:)))
        hasAnsweredTopics = defaults.bool(forKey: Key.answered)
        placement = Self.isAvailable
            ? AdPlacement(rawValue: defaults.string(forKey: Key.placement) ?? "") ?? .both
            : .none
        points = defaults.integer(forKey: Key.points)
        views = defaults.integer(forKey: Key.views)
        recentViews = (defaults.array(forKey: Key.recentViews) as? [Date]) ?? []
        current = Self.catalog[0]
        pickNext()
    }

    // MARK: Topics

    func setTopics(_ chosen: Set<AdTopic>) {
        topics = chosen
        hasAnsweredTopics = true
        let defaults = UserDefaults.standard
        defaults.set(chosen.map(\.rawValue).sorted(), forKey: Key.topics)
        defaults.set(true, forKey: Key.answered)
        pickNext()
    }

    func skipTopics() {
        setTopics([])
    }

    // MARK: Visibility

    /// An ad view appeared on screen.
    func viewerAppeared() {
        viewers += 1
        startTimerIfNeeded()
    }

    func viewerDisappeared() {
        viewers = max(0, viewers - 1)
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        // Only time the user could actually see counts: an ad on screen in the active app.
        guard isEnabled, viewers > 0, NSApp.isActive else { return }
        shownSeconds += 1
        if shownSeconds >= 1, !currentCounted { countView() }
        if shownSeconds >= Self.rotation { pickNext() }
    }

    private func countView() {
        currentCounted = true
        let hourAgo = Date.now.addingTimeInterval(-3600)
        recentViews.removeAll { $0 < hourAgo }
        guard recentViews.count < Self.hourlyLimit else { return }
        recentViews.append(.now)
        views += 1
        points += pointsPerAd
        let defaults = UserDefaults.standard
        defaults.set(points, forKey: Key.points)
        defaults.set(views, forKey: Key.views)
        defaults.set(recentViews, forKey: Key.recentViews)
    }

    /// Picks the next ad: one from a chosen topic most of the time, otherwise any.
    func pickNext() {
        let others = Self.catalog.filter { $0.id != current.id }
        let matching = others.filter { topics.contains($0.topic) }
        let fromTopics = !matching.isEmpty && Double.random(in: 0..<1) < 0.8
        current = (fromTopics ? matching : others).randomElement() ?? current
        reason = fromTopics
            ? String(localized: "Du hast „\(current.topic.name)“ als Thema gewählt. Margin hat das nur auf deinem Mac abgeglichen.")
            : String(localized: "Zufällig ausgewählt. Margin weiß nichts über dich und hat nichts über dich gesendet.")
        shownSeconds = 0
        currentCounted = false
    }

    // MARK: Catalog

    /// Built-in examples from made-up advertisers, shown until Margin's ad server exists.
    static let catalog: [MarginAd] = [
        MarginAd(id: "t1", topic: .technik, advertiser: "Werkbank Elektronik",
                 headline: "Reparieren statt wegwerfen", body: "Ersatzteile und Anleitungen für Laptop und Handy."),
        MarginAd(id: "t2", topic: .technik, advertiser: "Pixelhafen",
                 headline: "Monitore mit Ruhe im Bild", body: "Matte Displays für lange Arbeitstage."),
        MarginAd(id: "r1", topic: .reisen, advertiser: "Nordlicht Reisen",
                 headline: "Sieben Nächte Lofoten", body: "Kleine Gruppen, kurze Wege, lange Abende."),
        MarginAd(id: "r2", topic: .reisen, advertiser: "Schienenweit",
                 headline: "Mit dem Nachtzug nach Wien", body: "Einsteigen, schlafen, ankommen."),
        MarginAd(id: "s1", topic: .sport, advertiser: "Laufwerk",
                 headline: "Dein erster Halbmarathon", body: "Ein Trainingsplan, der sich nach dir richtet."),
        MarginAd(id: "s2", topic: .sport, advertiser: "Boulderhalle Kante",
                 headline: "Probestunde für zwei", body: "Schuhe und Kreide sind dabei."),
        MarginAd(id: "e1", topic: .essen, advertiser: "Röstwerk Fabrik",
                 headline: "Kaffee aus der Nachbarschaft", body: "Frisch geröstet, jeden Dienstag."),
        MarginAd(id: "e2", topic: .essen, advertiser: "Gemüsekiste Hofgut",
                 headline: "Was gerade wächst", body: "Saisonal, regional, an deine Tür."),
        MarginAd(id: "m1", topic: .mode, advertiser: "Faden & Form",
                 headline: "Pullover, die bleiben", body: "Merinowolle, fair gestrickt."),
        MarginAd(id: "f1", topic: .finanzen, advertiser: "Klarkonto",
                 headline: "Haushaltsbuch ohne Tabellen", body: "Ausgaben im Blick, Daten auf deinem Gerät."),
        MarginAd(id: "g1", topic: .spiele, advertiser: "Turmbau Spiele",
                 headline: "Ein Brettspiel für lange Abende", body: "Für zwei bis fünf, ab zehn Jahren."),
        MarginAd(id: "h1", topic: .gesundheit, advertiser: "Atemraum",
                 headline: "Zehn Minuten am Tag", body: "Kurze Übungen gegen den Schreibtischrücken."),
        MarginAd(id: "w1", topic: .wohnen, advertiser: "Grünzeug",
                 headline: "Pflanzen, die dir verzeihen", body: "Robust, auch wenn du das Gießen vergisst."),
        MarginAd(id: "b1", topic: .bildung, advertiser: "Lumen Lernen",
                 headline: "Spanisch in 15 Minuten am Tag", body: "Kurze Lektionen, echte Gespräche."),
        MarginAd(id: "k1", topic: .kultur, advertiser: "Kleine Bühne",
                 headline: "Jazz im Hinterhof", body: "Jeden Freitag, Eintritt frei."),
        MarginAd(id: "v1", topic: .mobilitaet, advertiser: "Kiezrad",
                 headline: "Lastenrad zum Ausleihen", body: "Stundenweise, ohne Abo."),
    ]
}
