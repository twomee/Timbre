import SwiftUI

/// What the CORRECTION row opens when there is a correction: what it is, and
/// its two actions. "Replace from Find" closes the sheet and opens Find (the
/// old correction stays until a new one is applied). "Remove correction" has no
/// confirmation, because a correction can be imported again; a failure goes
/// to the EQ screen's status line. The title names the target
/// ("<output>" or "<output> · <headphones>").
struct CorrectionSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                Section {
                    row("Name", EQText.correctionName(model.correction))
                    row("Filters", EQText.filterCount(filterCount))
                    // The name is the source when there is one, so show it only if different.
                    if let source = trimmed(model.correction?.source),
                        source != EQText.correctionName(model.correction)
                    {
                        row("Source", source)
                    }
                    if let name = trimmed(model.correction?.model) {
                        row("Model", name)
                    }
                }
                Section {
                    Button {
                        dismiss()
                        model.replaceCorrectionFromFind()
                    } label: {
                        Label("Replace from Find", systemImage: "magnifyingglass")
                    }
                    Button(role: .destructive) {
                        model.clearCorrection()
                        dismiss()
                    } label: {
                        Label("Remove correction", systemImage: "trash")
                            .foregroundColor(Theme.warning)
                    }
                }
            }
            .navigationTitle(model.targetName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
        // A removal from elsewhere (or a route change) leaves nothing to show.
        .onChange(of: model.correction == nil) { gone in if gone { dismiss() } }
    }

    private var filterCount: Int {
        FilterBudget.cost(model.correction?.filters ?? [])
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).opacity(0.6).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func trimmed(_ text: String?) -> String? {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }
}
