import Foundation

/// The country Tor tabs exit from, like a VPN location. Stored as a lower-case ISO 3166 code;
/// no value means automatic (Tor picks any exit).
enum TorExitCountry {
    static let defaultsKey = "Tor.exitCountry"

    /// Used for new Tor tabs. Changing the location in a tab also sets it.
    static var preferred: String? {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap { $0.isEmpty ? nil : $0 } }
        set { UserDefaults.standard.set(newValue ?? "", forKey: defaultsKey) }
    }

    /// German country name, e.g. "Schweiz" for "ch".
    static func name(for code: String) -> String {
        Locale(identifier: "de_DE").localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
    }

    /// Regional indicator flag, e.g. 🇨🇭 for "ch". Empty for codes that are not two letters.
    static func flag(for code: String) -> String {
        let letters = code.uppercased().unicodeScalars
        guard letters.count == 2, letters.allSatisfy({ ("A"..."Z").contains($0) }) else { return "" }
        return String(String.UnicodeScalarView(letters.compactMap { Unicode.Scalar(127_397 + $0.value) }))
    }

    static func label(for code: String?) -> String {
        guard let code else { return String(localized: "Automatisch") }
        return "\(flag(for: code)) \(name(for: code))"
    }
}
