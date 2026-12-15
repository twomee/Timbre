import SwiftUI

/// What the CORRECTION row opens when there is a correction: what it is, and
/// its two actions. "Replace from Find" closes the sheet and opens Find on the
/// correction's model (the old one stays until a new one is applied). "Remove
/// correction" has no confirmation, because a correction can be imported
/// again; a failure goes
/// to the EQ screen's status line. The title names the target
/// ("<output>" or "<output> · <headphones>").
struct CorrectionSheet: View {
    @ObservedObject var model: AppModel
    /// The output and headphones this sheet was opened for. Its actions act on
    /// this target or refuse; the sheet closes if what plays is no longer it.
    let target: AppModel.CorrectionTarget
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
                    if let rig = trimmed(model.correction?.rig) {
                        row("Rig", rig)
                    }
                }
                Section {
                    Button {
                        dismiss()
                        model.replaceFromFindTapped()
                    } label: {
                        Label("Replace from Find", systemImage: "magnifyingglass")
                    }
                    Button(role: .destructive) {
                        remove()
                    } label: {
                        Label("Remove correction", systemImage: "trash")
                            .foregroundColor(Theme.warning)
                    }
                }
                // A failed Remove leaves the sheet open; its reason shows here,
                // not behind the sheet.
                if let status = model.status {
                    Section {
                        StatusLine(status: status) { model.status = nil }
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
        // A replug or a headphones switch closes it instead of retargeting it;
        // so does a removal from elsewhere.
        .onChange(of: model.correctionTarget) { _ in closeIfStale() }
        .onChange(of: model.correction == nil) { gone in if gone { dismiss() } }
    }

    /// A refusal keeps the sheet open: the failure is on the status line and
    /// the user can try again.
    private func remove() {
        switch model.removeCorrection(of: target) {
        case .removed, .staleTarget: dismiss()
        case .failed: break
        }
    }

    private func closeIfStale() {
        if model.correctionTarget != target { dismiss() }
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
