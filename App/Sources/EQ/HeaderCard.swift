import SwiftUI

/// The output-first header: what is playing, which headphones (for outputs
/// that hold several), its switch, and the two layers. Every action has one
/// place: the SOUND row only displays (presets are the chips under the curve,
/// the layer the curve edits is the "Editing" switch above it); the
/// CORRECTION row opens Find, or the correction's sheet when there is one.
struct HeaderCard: View {
    @ObservedObject var model: AppModel
    /// The output and headphones the open correction sheet belongs to.
    @State private var sheetTarget: AppModel.CorrectionTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("🎧 Now playing through")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.secondaryAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.accent.opacity(0.18)))
                    Text(model.output.displayName)
                        .font(.system(size: 19, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if model.showsHeadphonesSwitcher {
                        HeadphonesSwitcher(model: model)
                            // A new output is a new view: a sheet or dialog left open
                            // across a replug closes instead of acting on it.
                            .id(model.output.deviceId)
                    }
                }
                Spacer(minLength: 12)
                Toggle("EQ for this output", isOn: enabledBinding)
                    .labelsHidden()
                    .tint(Theme.accent)
            }
            .padding(.bottom, 8)

            if model.output.isCallRoute {
                Text(EQText.callNotice)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.secondaryAccent)
                    .padding(.bottom, 6)
            }

            LayerRow(
                tag: "CORRECTION", name: correctionName, detail: correctionDetail,
                isSelected: model.selectedLayer == .correction, action: correctionTapped)
            LayerRow(
                tag: "+ SOUND", name: model.soundPresetName,
                detail: EQText.filterCount(FilterBudget.cost(model.soundFilters)),
                isSelected: model.selectedLayer == .sound, action: nil)
        }
        .padding(12)
        .timbreCard()
        .sheet(item: $sheetTarget) { target in
            CorrectionSheet(model: model, target: target)
        }
    }

    private func correctionTapped() {
        guard model.correctionRowTapped() == .showCorrectionSheet else { return }
        sheetTarget = model.correctionTarget
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { model.enabled }, set: { _ in model.toggleEnabled() })
    }

    private var correctionName: String {
        model.correction == nil ? "Add a correction" : EQText.correctionName(model.correction)
    }

    private var correctionDetail: String {
        guard let correction = model.correction else { return "Fixes your headphones' sound ›" }
        return EQText.filterCount(FilterBudget.cost(correction.filters)) + " ›"
    }
}

/// One layer of the header: a small tag over the layer's name, its filter
/// count on the right. The selected layer is tinted with the accent.
private struct LayerRow: View {
    let tag: String
    let name: String
    let detail: String
    let isSelected: Bool
    /// Nil for a display-only row: it is not a button and does nothing.
    let action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .overlay(separator, alignment: .top)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            content
                .overlay(separator, alignment: .top)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    private var separator: some View {
        Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
    }

    private var content: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(tag)
                    .font(.system(size: 9))
                    .tracking(0.7)
                    .opacity(isSelected ? 0.9 : 0.5)
                    .foregroundColor(isSelected ? Theme.secondaryAccent : .primary)
                Text(name)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            Spacer()
            Text(detail)
                .font(.system(size: 11))
                .opacity(0.6)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}
