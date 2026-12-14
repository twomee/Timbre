import SwiftUI

/// The values card: the selected point's values ("Peak · 6.57 kHz  +3.6 dB
/// Q 0.38"), how to edit it, and the model's status line.
struct FilterDetail: View {
    @ObservedObject var model: AppModel

    /// U+FE0E asks for the arrows' text presentation; without it iOS draws ↕ as an emoji.
    static let hint = "drag ↕\u{FE0E} gain · ↔\u{FE0E} frequency · pinch width · double-tap to add"

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let filter = model.selectedFilter {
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
            if let status = model.status {
                StatusLine(status: status) { model.status = nil }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .timbreCard()
    }
}
