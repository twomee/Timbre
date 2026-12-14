import SwiftUI

/// Asks for a name: a new preset ("Save as"), new headphones, or a new name
/// (Rename). A sheet, because a text field in an alert is iOS 16+. `commit` returns nil
/// when done (the sheet closes) or a message, shown in the sheet, which stays
/// open. The name is cut to `TextLimits.presetName` (the store's cap for
/// preset and headphones names) as it is typed.
struct NameSheet: View {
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
