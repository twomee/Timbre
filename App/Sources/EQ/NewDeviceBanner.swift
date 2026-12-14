import SwiftUI

/// "No correction for <name> yet. Find one": shown on the EQ tab while
/// `model.showsNewDeviceBanner` (the model decides; see AppModel). "Find one"
/// opens Find searching for the output's name; the close button hides it for
/// this device for good (stored app-locally).
struct NewDeviceBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Theme.secondaryAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                // Verbatim: the name comes from the system and is not markup.
                Text(verbatim: "No correction for \(model.newDeviceBannerName) yet.")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                Button("Find one", action: model.findCorrectionFromBanner)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.accent)
                    .buttonStyle(.plain)
            }
            Spacer(minLength: 8)
            Button(action: model.dismissNewDeviceBanner) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(0.7)
            .accessibilityLabel("Close")
        }
        .padding(.leading, 12)
        .padding(.vertical, 8)
        .padding(.trailing, 4)
        .timbreCard()
    }
}
