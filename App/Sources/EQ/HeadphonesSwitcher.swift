import SwiftUI

/// "Listening on: <name> ▾": which of the output's headphones are plugged in.
/// An analog plug reports no identity, so the user picks. Shown only for
/// outputs that hold headphones (wired, USB, other; `showsHeadphonesSwitcher`).
///
/// The menu lists the headphones (Default first, the active one checked),
/// then "Add headphones…", and for anything but Default "Rename…" and
/// "Delete…". Delete asks first: it is the one confirmation dialog, because it
/// removes those headphones' correction and their own Custom sound for good
/// (a named preset they used stays). Every failure goes to
/// the EQ screen's status line.
struct HeadphonesSwitcher: View {
    @ObservedObject var model: AppModel
    @State private var adding = false
    @State private var renaming: HeadphonesTarget?
    @State private var deleting: HeadphonesTarget?

    var body: some View {
        Menu {
            ForEach(model.headphones) { headphones in
                Button {
                    model.selectHeadphones(headphones.id)
                } label: {
                    if headphones.id == model.activeHeadphonesId {
                        Label(headphones.name, systemImage: "checkmark")
                    } else {
                        Text(headphones.name)
                    }
                }
            }
            Divider()
            Button {
                adding = true
            } label: {
                Label("Add headphones…", systemImage: "plus")
            }
            if let active = activeTarget {
                Button {
                    renaming = active
                } label: {
                    Label("Rename…", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    deleting = active
                } label: {
                    Label("Delete…", systemImage: "trash")
                }
            }
        } label: {
            Text("Listening on: \(model.activeHeadphonesName) ▾")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Theme.secondaryAccent)
                .lineLimit(1)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Listening on")
        .accessibilityValue(model.activeHeadphonesName)
        .accessibilityHint("Change headphones")
        .sheet(isPresented: $adding) {
            NameSheet(title: "Add headphones", actionTitle: "Add", initialName: "") { name in
                // Closes either way; a refusal or failure shows on the status line.
                model.addHeadphones(named: name)
                return nil
            }
        }
        .background(
            // A second sheet on the same view is ignored on iOS 15; hosting it
            // on a background view keeps both working.
            Color.clear.sheet(item: $renaming) { target in
                NameSheet(
                    title: "Rename headphones", actionTitle: "Rename", initialName: target.name
                ) { name in
                    model.renameHeadphones(target.id, to: name)
                    return nil
                }
            }
        )
        .confirmationDialog(
            "Delete \u{201C}\(deleting?.name ?? "")\u{201D}?", isPresented: isDeleting,
            titleVisibility: .visible, presenting: deleting
        ) { target in
            Button("Delete", role: .destructive) { model.deleteHeadphones(target.id) }
        } message: { _ in
            Text(
                "These headphones and their own Custom sound are removed, and Default is used. A named preset they used stays. This can't be undone."
            )
        }
    }

    /// The active headphones, when they are a stored entry (not Default).
    private var activeTarget: HeadphonesTarget? {
        guard let id = model.activeHeadphonesId else { return nil }
        return HeadphonesTarget(id: id, name: model.activeHeadphonesName)
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }
}

/// The headphones a menu item acted on, kept while its sheet or dialog is open.
private struct HeadphonesTarget: Identifiable {
    let id: String
    let name: String
}
