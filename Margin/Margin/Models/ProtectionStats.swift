import Foundation
import Observation

/// Running totals of what Margin blocked in normal tabs, for the start page. Only counts are
/// kept, never which sites; incognito and Tor tabs are not counted.
@Observable
final class ProtectionStats {
    static let shared = ProtectionStats()

    private enum Key {
        static let day = "ProtectionStats.day"
        static let blockedToday = "ProtectionStats.blockedToday"
        static let bannersToday = "ProtectionStats.bannersToday"
        static let blockedTotal = "ProtectionStats.blockedTotal"
    }

    private(set) var blockedToday: Int
    private(set) var bannersToday: Int
    private(set) var blockedTotal: Int
    /// Start of the day the "today" counts belong to.
    private var day: Date

    private init() {
        let defaults = UserDefaults.standard
        day = defaults.object(forKey: Key.day) as? Date ?? Calendar.current.startOfDay(for: .now)
        blockedToday = defaults.integer(forKey: Key.blockedToday)
        bannersToday = defaults.integer(forKey: Key.bannersToday)
        blockedTotal = defaults.integer(forKey: Key.blockedTotal)
        rollOverIfNeeded()
    }

    /// Requests and page elements the blocker stopped.
    func addBlocked(_ count: Int) {
        guard count > 0 else { return }
        rollOverIfNeeded()
        blockedToday += count
        blockedTotal += count
        save()
    }

    /// A cookie banner Margin rejected.
    func addRejectedBanner() {
        rollOverIfNeeded()
        bannersToday += 1
        save()
    }

    /// Starts all counts from zero.
    func reset() {
        day = Calendar.current.startOfDay(for: .now)
        blockedToday = 0
        bannersToday = 0
        blockedTotal = 0
        save()
    }

    /// Resets the "today" counts once a new day has started.
    func rollOverIfNeeded() {
        let today = Calendar.current.startOfDay(for: .now)
        guard today != day else { return }
        day = today
        blockedToday = 0
        bannersToday = 0
        save()
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(day, forKey: Key.day)
        defaults.set(blockedToday, forKey: Key.blockedToday)
        defaults.set(bannersToday, forKey: Key.bannersToday)
        defaults.set(blockedTotal, forKey: Key.blockedTotal)
    }
}
