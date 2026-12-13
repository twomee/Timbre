import SwiftUI

/// The EQ tab: the header card, the curve, the selected point, the Sound
/// chips and the filter total. The model decides everything; this view
/// lays out, keeps the curve in step with the filters and shows `alert`.
struct EQView: View {
    @ObservedObject var model: AppModel
    @StateObject private var curve = CurveModel(executor: DispatchWorkExecutor())

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                HeaderCard(model: model)
                CurveView(model: model, curve: curve)
                    .frame(minHeight: 140, maxHeight: 240)
                    .padding(.vertical, 4)
                FilterDetail(filter: model.selectedFilter)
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
        .alert("Timbre", isPresented: alertShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.alert ?? "")
        }
    }

    private func updateCurve() {
        curve.update(correction: model.correction?.filters ?? [], sound: model.soundFilters)
    }

    private var alertShown: Binding<Bool> {
        Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })
    }
}
