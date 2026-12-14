import SwiftUI

/// Colours and card style of the app (Global Constraints). Dark only.
enum Theme {
    /// Neon blue.
    static let accent = Color(rgb: 0x2F6BFF)
    /// Cyan: the correction line and the highlights.
    static let secondaryAccent = Color(rgb: 0x22E4F0)
    static let backgroundCenter = Color(rgb: 0x06303C)
    static let backgroundEdge = Color(rgb: 0x020509)
    /// Failures (a save or publish that didn't work), as opposed to refusals in the accent.
    static let warning = Color(rgb: 0xFFB454)

    static let cardFill = Color.white.opacity(0.06)
    static let cardCornerRadius: CGFloat = 16

    /// Radial gradient #06303C -> #020509 behind every screen.
    static var background: RadialGradient {
        RadialGradient(
            gradient: Gradient(colors: [backgroundCenter, backgroundEdge]),
            center: .top,
            startRadius: 0,
            endRadius: 700
        )
    }
}

extension Theme {
    /// The Sound curve's stroke: neon blue to cyan, left to right.
    static let soundGradient = Gradient(colors: [accent, secondaryAccent])

    /// The Sound curve's shading across a canvas of this width.
    static func soundShading(width: CGFloat) -> GraphicsContext.Shading {
        .linearGradient(
            soundGradient, startPoint: .zero, endPoint: CGPoint(x: width, y: 0))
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
