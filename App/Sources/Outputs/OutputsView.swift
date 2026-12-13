import SwiftUI

/// The Outputs tab: the output playing now, the remembered ones (each with its
/// own switch and a detail page) and the Sound new devices start with.
struct OutputsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Timbre switches by itself when the output changes.")
                            .font(.system(size: 12))
                            .opacity(0.7)
                        SectionLabel("Connected now")
                        ConnectedCard(model: model)
                        SectionLabel("Remembered")
                        RememberedList(model: model)
                        SectionLabel("New devices")
                        NewDeviceDefaultCard(model: model)
                        if let status = model.status {
                            StatusLine(status: status) { model.status = nil }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
            .navigationTitle("Outputs")
        }
        .navigationViewStyle(.stack)
    }
}

/// A small uppercase heading over a card.
struct SectionLabel: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.8)
            .foregroundColor(Theme.secondaryAccent)
            .padding(.top, 6)
    }
}

/// The SF Symbol for an output kind (all available on iOS 15).
func outputSymbol(_ kind: OutputKind) -> String {
    switch kind {
    case .speaker: return "iphone"
    case .bluetooth, .wired: return "headphones"
    case .usb: return "cable.connector"
    case .other: return "hifispeaker"
    }
}

/// The output playing now: its name, its switch and its layers.
private struct ConnectedCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: outputSymbol(model.output.kind))
                    .foregroundColor(Theme.secondaryAccent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.output.displayName)
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(1)
                    Text(
                        EQText.layersSummary(
                            correction: model.correction, soundName: model.soundPresetName)
                    )
                    .font(.system(size: 12))
                    .opacity(0.7)
                    .lineLimit(2)
                }
                Spacer(minLength: 8)
                Toggle("EQ for \(model.output.displayName)", isOn: enabledBinding)
                    .labelsHidden()
                    .tint(Theme.accent)
            }
            if model.output.isCallRoute {
                Text(EQText.callNotice)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.secondaryAccent)
            }
        }
        .padding(12)
        .timbreCard()
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { model.enabled }, set: { _ in model.toggleEnabled() })
    }
}

/// The remembered outputs other than the one playing. A row opens the
/// detail page; its switch turns that device's EQ on or off.
private struct RememberedList: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if model.remembered.isEmpty {
                Text("Outputs you connect are remembered here.")
                    .font(.system(size: 12))
                    .opacity(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            ForEach(Array(model.remembered.enumerated()), id: \.element.id) { index, state in
                if index > 0 { Divider().opacity(0.3).padding(.leading, 44) }
                HStack(spacing: 10) {
                    NavigationLink(
                        destination: OutputDetailView(model: model, deviceId: state.id)
                    ) {
                        RememberedRow(state: state)
                    }
                    .buttonStyle(.plain)
                    Toggle("EQ for \(state.output.displayName)", isOn: binding(for: state))
                        .labelsHidden()
                        .tint(Theme.accent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
        }
        .timbreCard()
    }

    private func binding(for state: RememberedOutputState) -> Binding<Bool> {
        Binding(
            get: { state.enabled },
            set: { model.setRememberedEnabled($0, deviceId: state.id) })
    }
}

private struct RememberedRow: View {
    let state: RememberedOutputState

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: outputSymbol(state.output.kind))
                .foregroundColor(Theme.secondaryAccent)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.output.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(
                    EQText.layersSummary(
                        correction: state.correction, soundName: state.soundPresetName)
                )
                .font(.system(size: 11))
                .opacity(0.65)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .opacity(0.4)
        }
        .contentShape(Rectangle())
    }
}

/// "New devices start with: <preset>", a menu over the presets.
private struct NewDeviceDefaultCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Menu {
            ForEach(model.newDeviceDefaultChoices, id: \.id) { preset in
                Button {
                    model.setNewDeviceDefault(preset.id)
                } label: {
                    if preset.id == model.globals.newDeviceDefaultPresetId {
                        Label(preset.name, systemImage: "checkmark")
                    } else {
                        Text(preset.name)
                    }
                }
            }
        } label: {
            HStack {
                Text("New devices start with: ")
                    .foregroundColor(.primary)
                    + Text(model.newDeviceDefaultName)
                    .foregroundColor(Theme.secondaryAccent)
                    .fontWeight(.semibold)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11))
                    .opacity(0.5)
            }
            .font(.system(size: 13))
            .padding(12)
            .contentShape(Rectangle())
        }
        .timbreCard()
    }
}
