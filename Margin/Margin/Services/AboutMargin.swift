import AppKit

/// Version, source code and licence texts, for the settings.
enum AboutMargin {
    static let sourceURL = URL(string: "https://github.com/ed-pietschmann/margin-testversion")!

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// The bundled notices of every open-source part Margin ships.
    static func openLicenses() {
        if let url = Bundle.main.url(forResource: "Lizenzen", withExtension: "txt") {
            NSWorkspace.shared.open(url)
        }
    }
}
