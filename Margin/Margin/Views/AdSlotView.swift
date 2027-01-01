import SwiftUI

/// Margin's own ad surface beside the page: the current ad on top, the points earned below.
///
/// Rules this surface must keep:
/// - Lives only in the browser chrome at the window edge. Never injected into web pages,
///   never drawn over page content.
/// - Never shown for incognito or Tor tabs (`TabKind.allowsMarginAds`), no tracking anywhere.
/// - The user can hide it at any time.
struct AdSlotView: View {
    private let ads = MarginAds.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(String(localized: "Margin"), color: Theme.tertiaryLabel)
                .padding(.bottom, 14)

            AdCardView(style: .surface)

            Spacer(minLength: 24)

            Divider().padding(.bottom, 14)
            EarningsView { ads.isChoosingTopics = true }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.page.opacity(0.6))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Margin-Fläche"))
    }
}
