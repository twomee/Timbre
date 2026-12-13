import SwiftUI

/// The selected point's values ("Peak · 6.57 kHz  +3.6 dB  Q 0.38") and how to edit it.
struct FilterDetail: View {
    let filter: EQFilter?

    static let hint = "drag ↕ gain · ↔ frequency · pinch width · double-tap to add"

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let filter {
                HStack(spacing: 10) {
                    Text(EQText.title(filter)).fontWeight(.bold)
                    Text(EQText.values(filter))
                }
                .font(.system(size: 12))
            } else {
                Text("Tap a point to see its values")
                    .font(.system(size: 12))
                    .opacity(0.8)
            }
            Text(Self.hint)
                .font(.system(size: 11))
                .opacity(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .timbreCard()
        .accessibilityElement(children: .combine)
    }
}
