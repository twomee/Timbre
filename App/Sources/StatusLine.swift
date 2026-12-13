import SwiftUI

/// The model's status (what went wrong last), shown in place on every screen,
/// never as a dialog, so it can't interrupt a drag. Accent for a refused
/// change, warning colour for a failure. Tapping it dismisses it; the next
/// successful action clears it.
struct StatusLine: View {
    let status: AppStatus
    let dismiss: () -> Void

    var body: some View {
        Button(action: dismiss) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(
                    systemName: status.isFailure
                        ? "exclamationmark.triangle.fill" : "info.circle")
                Text(status.message).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).opacity(0.6)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(status.isFailure ? Theme.warning : Theme.secondaryAccent)
            .padding(.top, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(status.message)
        .accessibilityHint("Dismisses the message")
    }
}
