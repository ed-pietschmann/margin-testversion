import SwiftUI

/// First start: four short questions in place of the browser. Every answer is saved at once and
/// can be changed in the settings; skipping keeps the defaults.
struct WelcomeView: View {
    let onFinish: () -> Void

    private enum Step: Int, CaseIterable {
        case welcome, search, help, look
    }

    @State private var step = Step.welcome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    content
                        .frame(maxWidth: 460, alignment: .leading)
                        .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - 96), alignment: .center)
                        .padding(.vertical, 12)
                        .id(step)
                        // The old step leaves at once, so two texts never overlap.
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
                .scrollBounceBehavior(.basedOnSize)
                controls
                    .frame(maxWidth: 460)
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
            }
            .padding(.horizontal, 32)
        }
        .background(Theme.page)
    }

    // MARK: Steps

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: WelcomeStep()
        case .search: SearchStep()
        case .help: HelpStep()
        case .look: LookStep()
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            if step == .welcome {
                Button("Überspringen", action: onFinish)
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.secondaryLabel)
                    .help(String(localized: "Mit den Standardeinstellungen loslegen"))
            } else {
                Button("Zurück") { move(by: -1) }
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { item in
                    Capsule()
                        .fill(item == step ? Theme.accent : Theme.pressedFill)
                        .frame(width: item == step ? 18 : 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Schritt \(step.rawValue + 1) von \(Step.allCases.count)"))
            Spacer()
            Button(step == .look ? "Los geht’s" : "Weiter") {
                if step == .look { onFinish() } else { move(by: 1) }
            }
            .buttonStyle(AccentButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
    }

    private func move(by offset: Int) {
        guard let next = Step(rawValue: step.rawValue + offset) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { step = next }
    }
}

/// Pilcr accent with readable text: ink on amber in dark mode, white on umber in light mode.
private struct AccentButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(13, weight: .semibold))
            .foregroundStyle(colorScheme == .dark ? Theme.darkFrame : .white)
            .padding(.horizontal, 18)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)
                    .fill(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1))
            )
    }
}

private struct StepHeader: View {
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Theme.font(28, weight: .semibold))
                .foregroundStyle(Theme.label)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(Theme.font(14))
                .foregroundStyle(Theme.secondaryLabel)
                .lineSpacing(3)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 24)
    }
}

// MARK: - Steps

private struct WelcomeStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MarginMark(size: 72)
                .padding(.bottom, 24)
            StepHeader(title: "Willkommen bei Margin",
                       text: "Margin blockiert Werbung und Tracker von selbst. Du brauchst dafür nichts einzustellen und kein Konto.")
            DefaultBrowserRow()
                .controlSize(.large)
            Text("Links aus Mail, Nachrichten und anderen Apps öffnen sich dann in Margin.")
                .font(Theme.font(12))
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }
}

private struct SearchStep: View {
    @AppStorage(SearchEngine.key) private var engine = SearchEngine.duckDuckGo

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "Womit möchtest du suchen?",
                       text: "Gilt für alles, was du ins Adressfeld tippst und keine Adresse ist.")
            VStack(spacing: 2) {
                ForEach(SearchEngine.allCases.filter { $0 != .custom }) { item in
                    ChoiceRow(title: item.name, isSelected: item == engine) { engine = item }
                }
            }
            .padding(.horizontal, -12)
        }
    }
}

private struct HelpStep: View {
    @AppStorage(CookieBanner.automaticKey) private var cookies = CookieBanner.Automatic.off
    @AppStorage(SecurityPreferences.httpsOnlyKey) private var httpsOnly = SecurityPreferences.httpsOnlyDefault
    @AppStorage(MediaPreferences.autoPictureInPictureKey) private var autoPiP = true
    @AppStorage(OnlineTranslator.key) private var online = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "Was soll Margin übernehmen?",
                       text: "Du kannst alles später in den Einstellungen ändern.")
            VStack(alignment: .leading, spacing: 18) {
                SwitchRow(title: "Cookie-Banner automatisch ablehnen",
                          text: "Margin klickt für dich auf „Ablehnen“, wo es den Knopf findet.",
                          isOn: Binding(get: { cookies == .reject }, set: { cookies = $0 ? .reject : .off }))
                SwitchRow(title: "Vor unverschlüsselten Seiten warnen",
                          text: "Du kannst sie danach trotzdem öffnen.",
                          isOn: $httpsOnly)
                SwitchRow(title: "Videos beim Tabwechsel schweben lassen",
                          text: "Ein laufendes Video spielt in einem kleinen Fenster weiter.",
                          isOn: $autoPiP)
                SwitchRow(title: "Seiten online übersetzen",
                          text: "Schnell, aber beim Übersetzen geht der Seitentext an Google. Aus heißt: nur auf deinem Mac, ab macOS 15.",
                          isOn: $online)
            }
        }
    }
}

private struct LookStep: View {
    @AppStorage(AppearanceMode.key) private var appearance = AppearanceMode.system

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "Hell oder dunkel?",
                       text: "Probier es aus, Margin ändert sich sofort.")
            VStack(spacing: 2) {
                ForEach(AppearanceMode.allCases) { mode in
                    ChoiceRow(title: mode.name, text: mode.detail, isSelected: mode == appearance) { appearance = mode }
                }
            }
            .padding(.horizontal, -12)
        }
    }
}

// MARK: - Rows

private struct ChoiceRow: View {
    let title: String
    var text: String?
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Theme.accent : Theme.tertiaryLabel)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.font(14, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(Theme.label)
                    if let text {
                        Text(text)
                            .font(Theme.font(12))
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)
                    .fill(isSelected ? Theme.selectedFill : isHovering ? Theme.hoverFill : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SwitchRow: View {
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.font(14, weight: .medium))
                    .foregroundStyle(Theme.label)
                Text(text)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }
}
