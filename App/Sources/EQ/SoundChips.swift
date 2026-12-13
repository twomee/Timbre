import SwiftUI

/// The Sound row: "None" (Flat), the built-ins, the user presets, and
/// "＋ Save as…" which asks for a name and saves the current Sound.
struct SoundChipsRow: View {
    @ObservedObject var model: AppModel
    @State private var naming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("SOUND · applies to \(model.output.displayName)")
                .font(.system(size: 11))
                .opacity(0.6)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(chips, id: \.presetId) { chip in
                        Chip(title: chip.title, isOn: chip.isSelected) {
                            model.selectSound(chip.presetId)
                        }
                    }
                    Chip(title: "＋ Save as…", isOn: false) { naming = true }
                }
                .padding(.vertical, 2)
            }
        }
        .sheet(isPresented: $naming) {
            PresetNameSheet(model: model)
        }
    }

    private var chips: [SoundChip] {
        SoundChips.chips(
            presets: model.presets, selectedId: model.soundPresetId,
            selectedName: model.soundPresetName)
    }
}

private struct Chip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(isOn ? .white : Color(white: 0.82))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isOn ? Theme.accent : Color.white.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Asks for the new preset's name. A sheet, because a text field in an alert
/// is iOS 16+. A refusal is shown in the sheet, which stays open.
private struct PresetNameSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .submitLabel(.done)
                        .onSubmit(commit)
                } footer: {
                    if let error {
                        Text(error).foregroundColor(Theme.warning)
                    }
                }
            }
            .navigationTitle("Save Sound as")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: commit).disabled(isBlank)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var isBlank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The model checks the name and the Sound; its reason stays in the sheet.
    private func commit() {
        guard !isBlank else { return }
        if model.saveSoundAs(name: name) {
            dismiss()
        } else {
            error = model.status?.message
            model.status = nil  // shown here, not also behind the sheet
        }
    }
}
