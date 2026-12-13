import SwiftUI

/// The Sound row: "None" (Flat), the built-ins, the user presets, and
/// "＋ Save as…" which asks for a name and saves the current Sound. A user
/// preset's chip has a long-press menu: Rename… (a sheet) and Delete… (the one
/// confirmation dialog the app shows, because it cannot be undone). A failed
/// rename or delete is shown on the EQ screen's status line.
struct SoundChipsRow: View {
    @ObservedObject var model: AppModel
    @State private var naming = false
    @State private var renaming: PresetTarget?
    @State private var deleting: PresetTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("SOUND · applies to \(model.output.displayName)")
                .font(.system(size: 11))
                .opacity(0.6)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(chips, id: \.presetId) { chip in
                        chipView(chip)
                    }
                    Chip(title: "＋ Save as…", isOn: false) { naming = true }
                }
                .padding(.vertical, 2)
            }
            .sheet(item: $renaming) { target in
                PresetNameSheet(
                    title: "Rename Sound", actionTitle: "Rename", initialName: target.name
                ) { name in
                    // Closes either way; a refusal or failure shows on the status line.
                    model.renamePreset(target.id, to: name)
                    return nil
                }
            }
        }
        .sheet(isPresented: $naming) {
            PresetNameSheet(title: "Save Sound as", actionTitle: "Save", initialName: "") {
                name in
                if model.saveSoundAs(name: name) { return nil }
                let message = model.status?.message
                model.status = nil  // shown in the sheet, not also behind it
                return message
            }
        }
        .confirmationDialog(
            "Delete \u{201C}\(deleting?.name ?? "")\u{201D}?", isPresented: isDeleting,
            titleVisibility: .visible, presenting: deleting
        ) { target in
            Button("Delete", role: .destructive) { model.deletePreset(target.id) }
        } message: { _ in
            Text("Outputs that use it go back to the new-device Sound. This can't be undone.")
        }
    }

    @ViewBuilder
    private func chipView(_ chip: SoundChip) -> some View {
        let button = Chip(title: chip.title, isOn: chip.isSelected) {
            model.selectSound(chip.presetId)
        }
        if chip.canRename || chip.canDelete {
            button.contextMenu {
                if chip.canRename {
                    Button {
                        renaming = PresetTarget(chip)
                    } label: {
                        Label("Rename…", systemImage: "pencil")
                    }
                }
                if chip.canDelete {
                    Button(role: .destructive) {
                        deleting = PresetTarget(chip)
                    } label: {
                        Label("Delete…", systemImage: "trash")
                    }
                }
            }
        } else {
            button
        }
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var chips: [SoundChip] {
        SoundChips.chips(
            presets: model.presets, selectedId: model.soundPresetId,
            selectedName: model.soundPresetName)
    }
}

/// The preset a menu acted on.
private struct PresetTarget: Identifiable {
    let id: String
    let name: String

    init(_ chip: SoundChip) {
        id = chip.presetId
        name = chip.title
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

/// Asks for a preset's name: a new one ("Save as") or a new name (Rename).
/// A sheet, because a text field in an alert is iOS 16+. `commit` returns nil
/// when done (the sheet closes) or a message, shown in the sheet, which stays
/// open. The name is cut to `TextLimits.presetName` as it is typed.
private struct PresetNameSheet: View {
    let title: String
    let actionTitle: String
    let commit: (String) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var error: String?

    init(
        title: String, actionTitle: String, initialName: String,
        commit: @escaping (String) -> String?
    ) {
        self.title = title
        self.actionTitle = actionTitle
        self.commit = commit
        _name = State(initialValue: initialName)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("Name", text: $name.limited(to: TextLimits.presetName))
                        .submitLabel(.done)
                        .onSubmit(done)
                } footer: {
                    if let error {
                        Text(error).foregroundColor(Theme.warning)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(actionTitle, action: done).disabled(isBlank)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var isBlank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func done() {
        guard !isBlank else { return }
        error = commit(name)
        if error == nil { dismiss() }
    }
}
