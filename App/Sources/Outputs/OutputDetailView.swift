import SwiftUI

/// One remembered output: its switch, its headphones (for outputs that hold
/// several), the active headphones' two layers, "Remove correction" (when
/// they have one) and "Forget".
struct OutputDetailView: View {
    @ObservedObject var model: AppModel
    let deviceId: String
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingForget = false

    private var state: RememberedOutputState? {
        model.remembered.first { $0.id == deviceId }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if let state {
                content(state)
            } else {
                // Forgotten, or now playing (it is then the connected output).
                Text("This output is no longer in the list.")
                    .font(.system(size: 13))
                    .opacity(0.7)
            }
        }
        .navigationTitle(state?.output.displayName ?? "Output")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ state: RememberedOutputState) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: outputSymbol(state.output.kind))
                        .foregroundColor(Theme.secondaryAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.output.displayName)
                            .font(.system(size: 17, weight: .bold))
                        (Text("Last seen ") + Text(state.output.lastSeen, style: .date))
                            .font(.system(size: 11))
                            .opacity(0.6)
                    }
                    Spacer(minLength: 8)
                    Toggle(
                        "EQ for \(state.output.displayName)",
                        isOn: Binding(
                            get: { state.enabled },
                            set: { model.setRememberedEnabled($0, deviceId: deviceId) })
                    )
                    .labelsHidden()
                    .tint(Theme.accent)
                }
                .padding(12)
                .timbreCard()

                if state.output.kind.holdsHeadphones || state.headphones.count > 1 {
                    SectionLabel("Headphones")
                    HeadphonesList(
                        headphones: state.headphones, activeId: state.activeHeadphonesId)
                    Text("Correction and Sound below are the checked headphones'.")
                        .font(.system(size: 11))
                        .opacity(0.6)
                }

                SectionLabel("Correction")
                LayerCard(
                    title: EQText.correctionName(state.correction),
                    detail: correctionDetail(state.correction))
                if state.correction != nil {
                    Button(role: .destructive) {
                        model.clearCorrection(deviceId: deviceId)
                    } label: {
                        Label("Remove correction", systemImage: "trash")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundColor(Theme.warning)
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                }
                SectionLabel("Sound")
                LayerCard(title: state.soundPresetName, detail: nil)
                Text("Connect this output to edit its layers or switch headphones on the EQ tab.")
                    .font(.system(size: 11))
                    .opacity(0.6)

                Button(role: .destructive) {
                    confirmingForget = true
                } label: {
                    Text("Forget this output")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(12)
                }
                .foregroundColor(Theme.warning)
                .timbreCard()
                .padding(.top, 8)
                .confirmationDialog(
                    "Forget \(state.output.displayName)?", isPresented: $confirmingForget,
                    titleVisibility: .visible
                ) {
                    Button("Forget", role: .destructive) {
                        model.forget(deviceId: deviceId)
                        dismiss()
                    }
                } message: {
                    Text(
                        "Its headphones, corrections and Sounds are removed. It comes back when it connects again."
                    )
                }

                if let status = model.status {
                    StatusLine(status: status) { model.status = nil }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func correctionDetail(_ correction: Correction?) -> String? {
        guard let correction else { return nil }
        let model = correction.model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let count = EQText.filterCount(FilterBudget.cost(correction.filters))
        return model.isEmpty ? count : "\(model) · \(count)"
    }
}

/// The output's headphones, Default first; the active one is checked.
private struct HeadphonesList: View {
    let headphones: [HeadphonesInfo]
    let activeId: String?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(headphones) { item in
                HStack {
                    Text(item.name).font(.system(size: 14))
                    Spacer()
                    if item.id == activeId {
                        Image(systemName: "checkmark")
                            .foregroundColor(Theme.secondaryAccent)
                            .accessibilityLabel("Active")
                    }
                }
                .padding(.vertical, 9)
                .overlay(
                    Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
                        .opacity(item.id == headphones.first?.id ? 0 : 1),
                    alignment: .top)
            }
        }
        .padding(.horizontal, 12)
        .timbreCard()
    }
}

private struct LayerCard: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14, weight: .semibold))
            if let detail {
                Text(detail).font(.system(size: 11)).opacity(0.65)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .timbreCard()
    }
}
