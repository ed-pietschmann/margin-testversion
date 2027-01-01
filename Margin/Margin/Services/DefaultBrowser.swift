import AppKit
import Observation

/// Whether Margin is the Mac's default browser, and the way to change it. macOS does not let
/// sandboxed apps switch it themselves (`setDefaultApplication` fails with permErr), so Margin
/// opens the right page of System Settings and notices the change when the user comes back.
@Observable
final class DefaultBrowser {
    static let shared = DefaultBrowser()

    private(set) var isDefault = false
    /// System Settings was opened from here, so the row explains what to pick there.
    private(set) var hasOpenedSettings = false
    @ObservationIgnored private var observer: Any?

    private init() {
        refresh()
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Started from the disk image, or from the read-only copy macOS makes of a quarantined app.
    /// Such a path disappears, so it must not become the default browser.
    var mustMoveToApplications: Bool {
        let path = Bundle.main.bundlePath
        return path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/Margin")
    }

    func refresh() {
        let handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
        isDefault = handler.flatMap { Bundle(url: $0)?.bundleIdentifier } == Bundle.main.bundleIdentifier
    }

    /// "Schreibtisch & Dock" holds the default browser menu.
    func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") else { return }
        hasOpenedSettings = true
        NSWorkspace.shared.open(url)
    }
}
