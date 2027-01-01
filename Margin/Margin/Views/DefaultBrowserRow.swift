import SwiftUI

/// "Is Margin the default browser?" with the way to change it. Used by the first-run flow and
/// the settings.
struct DefaultBrowserRow: View {
    private let browser = DefaultBrowser.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if browser.isDefault {
                Label("Margin ist dein Standardbrowser", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
            } else if browser.mustMoveToApplications {
                Label("Zieh Margin zuerst in den Ordner „Programme“ und starte es von dort.",
                      systemImage: "folder")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button("Als Standardbrowser festlegen …") { browser.openSystemSettings() }
                Text(browser.hasOpenedSettings
                     ? "Scroll in den Systemeinstellungen nach unten zu „Standard-Webbrowser“, wähle Margin aus und komm dann hierher zurück."
                     : "Öffnet die Systemeinstellungen. Dort wählst du weiter unten bei „Standard-Webbrowser“ Margin aus.")
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { browser.refresh() }
    }
}
