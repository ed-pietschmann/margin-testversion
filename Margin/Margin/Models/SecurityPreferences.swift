import Foundation

/// Security switches that apply to every tab, not just Tor tabs.
enum SecurityPreferences {
    static let httpsOnlyKey = "Security.httpsOnlyEverywhere"

    /// Default for the switch: on. Plain HTTP is never blocked outright, it gets a warning page
    /// with "Trotzdem öffnen".
    static let httpsOnlyDefault = true

    /// Normal tabs ask for HTTPS first and warn before plain HTTP, like Tor tabs always do.
    /// Local addresses are exempt.
    static var httpsOnlyEverywhere: Bool {
        UserDefaults.standard.object(forKey: httpsOnlyKey) as? Bool ?? httpsOnlyDefault
    }

    /// Hosts that never get upgraded in normal tabs: local development servers and devices
    /// in the home network rarely have certificates.
    static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") || !host.contains(".") {
            return true
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}
