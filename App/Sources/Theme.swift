import SwiftUI

/// Colours and card style of the app (Global Constraints). Dark only.
enum Theme {
    static let accent = Color(rgb: 0x7C6CFF)
    static let secondaryAccent = Color(rgb: 0xB9B0FF)
    static let backgroundCenter = Color(rgb: 0x1D1B3A)
    static let backgroundEdge = Color(rgb: 0x0B0B14)
    /// Failures (a save or publish that didn't work), as opposed to refusals in the accent.
    static let warning = Color(rgb: 0xFFB454)

    static let cardFill = Color.white.opacity(0.06)
    static let cardCornerRadius: CGFloat = 16

    /// Radial gradient #1d1b3a -> #0b0b14 behind every screen.
    static var background: RadialGradient {
        RadialGradient(
            gradient: Gradient(colors: [backgroundCenter, backgroundEdge]),
            center: .top,
            startRadius: 0,
            endRadius: 700
        )
    }
}

/// A card: white at 6 % opacity, corner radius 16.
struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                .fill(Theme.cardFill)
        )
    }
}

extension View {
    func timbreCard() -> some View {
        modifier(CardStyle())
    }
}

extension Color {
    /// A colour from a 0xRRGGBB literal, in sRGB.
    fileprivate init(rgb: UInt32) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255,
            opacity: 1
        )
    }
}
