import SwiftUI

/// The ad currently showing, in the Margin surface (tall) or on the start page (one row).
/// Reports itself to `MarginAds` while on screen, so only ads someone could see count.
struct AdCardView: View {
    enum Style { case surface, row }

    let style: Style
    private let ads = MarginAds.shared
    @State private var isShowingReason = false

    var body: some View {
        let ad = ads.current
        Group {
            switch style {
            case .surface: surface(ad)
            case .row: row(ad)
            }
        }
        .id(ad.id)
        .transition(.opacity)
        .animation(.easeOut(duration: 0.35), value: ad.id)
        .onAppear { ads.viewerAppeared() }
        .onDisappear { ads.viewerDisappeared() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Anzeige von \(ad.advertiser)"))
    }

    // MARK: Margin surface

    private func surface(_ ad: MarginAd) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("Anzeige")
                if ad.isExample { exampleTag }
                Spacer()
                reasonButton
            }
            .font(Theme.font(11))
            .foregroundStyle(Theme.tertiaryLabel)

            symbolTile(ad, size: 44)

            VStack(alignment: .leading, spacing: 4) {
                Text(ad.advertiser)
                    .font(Theme.font(11, weight: .medium))
                    .foregroundStyle(Theme.secondaryLabel)
                Text(ad.headline)
                    .font(Theme.font(15, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ad.body)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let url = ad.url {
                Link("Ansehen", destination: url)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    // MARK: Start page row

    private func row(_ ad: MarginAd) -> some View {
        HStack(spacing: 14) {
            symbolTile(ad, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ad.advertiser)
                        .font(Theme.font(11, weight: .medium))
                        .foregroundStyle(Theme.secondaryLabel)
                    Text("· Anzeige")
                        .font(Theme.font(11))
                        .foregroundStyle(Theme.tertiaryLabel)
                    if ad.isExample { exampleTag.font(Theme.font(10)) }
                }
                Text(ad.headline)
                    .font(Theme.font(14, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                Text(ad.body)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let url = ad.url {
                Link("Ansehen", destination: url)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            reasonButton
        }
    }

    // MARK: Parts

    private func symbolTile(_ ad: MarginAd, size: CGFloat) -> some View {
        Image(systemName: ad.topic.symbol)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(ad.topic.color)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(ad.topic.color.opacity(0.14)))
            .accessibilityHidden(true)
    }

    private var exampleTag: some View {
        Text("Beispiel")
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Theme.fieldFill))
            .help(String(localized: "Margin zeigt Beispiel-Anzeigen erfundener Firmen, bis echte Werbepartner dabei sind."))
    }

    private var reasonButton: some View {
        Button { isShowingReason.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiaryLabel)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Warum diese Anzeige?"))
        .accessibilityLabel(String(localized: "Warum diese Anzeige?"))
        .popover(isPresented: $isShowingReason, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Warum diese Anzeige?")
                    .font(Theme.font(13, weight: .semibold))
                Text(ads.reason)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Margin-Anzeigen verfolgen dich nicht und laufen nie in Inkognito- oder Tor-Tabs.")
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.tertiaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(width: 260)
        }
    }
}

/// Points earned so far, honest about payout not existing yet.
struct EarningsView: View {
    private let ads = MarginAds.shared
    var onChooseTopics: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ads.points.formatted())
                    .font(Theme.font(22, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.label)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.3), value: ads.points)
                Text("Punkte · \(ads.views.formatted()) Anzeigen gesehen")
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.secondaryLabel)
            }

            if ads.topics.isEmpty {
                Button(action: onChooseTopics) {
                    Label("Themen wählen: +25 % Punkte", systemImage: "sparkles")
                        .font(Theme.font(12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
            } else {
                Text("\(MarginAds.topicPoints) Punkte je Anzeige, mit deinen Themen")
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.tertiaryLabel)
            }

            Text("Die Auszahlung kommt später. Was ein Punkt wert ist, steht noch nicht fest.")
                .font(Theme.font(11))
                .foregroundStyle(Theme.tertiaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Topic chips in a flowing grid; used in the first-run sheet and in the settings.
struct TopicGrid: View {
    @Binding var selection: Set<AdTopic>

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(AdTopic.allCases) { topic in
                let isOn = selection.contains(topic)
                Button {
                    if isOn { selection.remove(topic) } else { selection.insert(topic) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: topic.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isOn ? .white : topic.color)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isOn ? topic.color : topic.color.opacity(0.14)))
                        Text(topic.name)
                            .font(Theme.font(13, weight: isOn ? .medium : .regular))
                            .foregroundStyle(Theme.label)
                        Spacer(minLength: 0)
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isOn ? Theme.selectedFill : Theme.fieldFill))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isOn ? Theme.accent.opacity(0.5) : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// Asked once: which topics should ads be about. Skipping is fine; choosing earns more.
struct TopicChoiceSheet: View {
    @State private var selection: Set<AdTopic> = MarginAds.shared.topics
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Wofür interessierst du dich?")
                    .font(Theme.font(20, weight: .semibold))
                Text("Margin zeigt dir dann eher passende Anzeigen, und du bekommst \(MarginAds.topicPoints) statt \(MarginAds.basePoints) Punkte je Anzeige. Deine Wahl bleibt auf diesem Mac.")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TopicGrid(selection: $selection)

            HStack {
                Text("Später änderbar in den Einstellungen (⌘,).")
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.tertiaryLabel)
                Spacer()
                Button("Keine Werbung") {
                    MarginAds.shared.placement = .none
                    MarginAds.shared.skipTopics()
                    dismiss()
                }
                .help(String(localized: "Margin zeigt dann gar keine Anzeigen. Punkte gibt es dann keine."))
                Button("Überspringen") {
                    MarginAds.shared.skipTopics()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(selection.isEmpty ? "Themen wählen" : "\(selection.count) Themen übernehmen") {
                    MarginAds.shared.setTopics(selection)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection.isEmpty)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 620)
    }
}
