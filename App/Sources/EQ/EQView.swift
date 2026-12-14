import SwiftUI

/// The EQ tab: the header card, the new-device banner, the curve, the selected point, the Sound
/// chips and the filter total. The model decides everything; this view
/// lays out and keeps the curve in step with the filters. `model.status` is
/// shown as a status line in the values card, never as a dialog.
struct EQView: View {
    @ObservedObject var model: AppModel
    @StateObject private var curve = CurveModel(executor: DispatchWorkExecutor())

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                HeaderCard(model: model)
                if model.showsNewDeviceBanner { NewDeviceBanner(model: model) }
                if model.showsLayerSwitch { layerSwitch }
                CurveView(model: model, curve: curve)
                    .frame(minHeight: 140, maxHeight: 240)
                    .padding(.vertical, 4)
                FilterDetail(model: model)
                SoundChipsRow(model: model)
                Text(EQText.footer(total: model.budgetTotal))
                    .font(.system(size: 11))
                    .opacity(0.6)
                    .padding(.top, 4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
        }
        .onAppear(perform: updateCurve)
        .onChange(of: model.soundFilters) { _ in updateCurve() }
        .onChange(of: model.correction) { _ in updateCurve() }
    }

    /// Which layer's points the curve shows and edits. Only offered when
    /// there is a correction; without one the curve edits the Sound.
    private var layerSwitch: some View {
        HStack(spacing: 10) {
            Text("Editing:")
                .font(.system(size: 12))
                .opacity(0.7)
                .accessibilityHidden(true)
            Picker("Editing", selection: $model.selectedLayer) {
                Text("Correction").tag(Layer.correction)
                Text("Sound").tag(Layer.sound)
            }
            .pickerStyle(.segmented)
        }
    }

    private func updateCurve() {
        curve.update(correction: model.correction?.filters ?? [], sound: model.soundFilters)
    }
}
