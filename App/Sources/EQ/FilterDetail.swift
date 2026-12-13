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
            if let text = model.alert, let kind = model.alertKind {
                StatusLine(text: text, kind: kind) { model.alert = nil }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .timbreCard()
    }
}

/// What went wrong last, shown in place, never as a dialog, so it can't
/// interrupt a drag. Accent for a refused change, warning colour for a
/// failure. Tapping it dismisses it; the next successful action clears it.
private struct StatusLine: View {
    let text: String
    let kind: AppModel.AlertKind
    let dismiss: () -> Void

    var body: some View {
        Button(action: dismiss) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(
                    systemName: kind == .failure ? "exclamationmark.triangle.fill" : "info.circle")
                Text(text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).opacity(0.6)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(kind == .failure ? Theme.warning : Theme.secondaryAccent)
            .padding(.top, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityHint("Dismisses the message")
    }
}
