import SwiftUI

/// The Margin mark: a black, rounded sheet with an amber margin bar at a quarter of its width.
/// Follows the Pilcr brand mark's proportions (bar from 24 to 36 of 96) but with soft, app-icon
/// corners instead of the brand system's hard edges.
struct MarginMark: View {
    var size: CGFloat = 16

    private static let ink = Color(nsColor: NSColor(srgbRed: 0x1A/255, green: 0x17/255, blue: 0x12/255, alpha: 1))

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack(alignment: .leading) {
            Self.ink
            Rectangle()
                .fill(Theme.amber)
                .frame(width: size * 12 / 96)
                .offset(x: size * 24 / 96)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        // A hairline keeps the black sheet readable on dark grounds.
        .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

#Preview {
    HStack { MarginMark(size: 96); MarginMark(size: 96).environment(\.colorScheme, .dark) }.padding()
}
