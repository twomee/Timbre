import SwiftUI
import UniformTypeIdentifiers

/// The Find tab: search AutoEq (when the setting is on), or bring in a
/// correction from a file or pasted text; preview it and apply it to the
/// current output's active headphones ("Apply to USB-C Adapter · KZ ZSN";
/// just the output for Default). Errors are shown in place (never as a
/// dialog).
struct FindView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var find: FindModel

    /// A file or pasted correction waiting to be applied. An AutoEq result
    /// is never copied here: it is read from `find.preview`, so it disappears
    /// the moment the model drops it (a new selection, a failure, a cancel,
    /// search turned off).
    @State private var imported: ParsedCorrection?
    /// The editable fields of whichever preview is shown, filled in when it
    /// appears.
    @State private var modelName = ""
    @State private var source = CorrectionImport.defaultSource
    @State private var showingImporter = false
    @State private var showingPaste = false
    @State private var applied: String?
    /// Import problems, kept on this screen (the model's status is shared by every tab).
    @State private var importStatus: AppStatus?
    /// Bumped by every import, so a slow file read that finishes after a newer
    /// pick or paste is dropped.
    @State private var readGeneration = 0
    private static let fileReader = DispatchWorkExecutor()
    private static let previewID = "preview"
    /// A build without AutoEq search (AUTOEQ_SEARCH=0) only imports, so its
    /// intro does not point at AutoEq.
    private static let intro =
        BuildFeatures.autoEqSearch
        ? "A correction is AutoEq's measured fix that makes a headphone model sound neutral. Your Sound is applied on top."
        : "A correction is a measured fix that makes a headphone model sound neutral. Import its ParametricEQ.txt file or paste its text. Your Sound is applied on top."

    /// The preview on screen: the model's AutoEq result, else an import.
    private var shown: (parsed: ParsedCorrection, rig: String?)? {
        if let preview = find.preview { return (preview.parsed, preview.rig) }
        return imported.map { ($0, nil) }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Find a correction")
                            .font(.system(size: 22, weight: .bold))
                        Text(Self.intro)
                            .font(.system(size: 13))
                            .opacity(0.7)
                        if find.searchEnabled {
                            AutoEqSearchSection(find: find)
                        }
                        if let status = importStatus {
                            StatusLine(status: status) { importStatus = nil }
                        }
                        if let status = model.status {
                            StatusLine(status: status) { model.status = nil }
                        }
                        if let applied {
                            Text(applied)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Theme.secondaryAccent)
                        }
                        if let shown {
                            ImportPreview(
                                parsed: shown.parsed, modelName: $modelName, source: $source,
                                rig: shown.rig,
                                applyTitle: model.applyCorrectionTitle, apply: apply
                            )
                            .id(Self.previewID)
                        }
                        if find.searchEnabled {
                            SectionLabel("Or bring your own")
                        }
                        actionButton("Import a ParametricEQ.txt file", systemImage: "doc") {
                            showingImporter = true
                        }
                        actionButton("Paste text", systemImage: "doc.on.clipboard") {
                            showingPaste = true
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .onChange(of: shown?.parsed) { parsed in
                    guard parsed != nil else { return }
                    withAnimation { scroller.scrollTo(Self.previewID, anchor: .top) }
                }
            }
        }
        .onChange(of: find.preview) { preview in
            guard let preview else { return }
            beginImport()
            readGeneration += 1  // a file read still running must not replace it
            imported = nil
            modelName = preview.modelName
            source = preview.source
        }
        // A download started: nothing stays applicable until it arrives.
        .onChange(of: find.downloading) { entry in
            if entry != nil { imported = nil }
        }
        .onChange(of: model.output.deviceId) { _ in applied = nil }
        .onChange(of: model.activeHeadphonesId) { _ in applied = nil }
        .fileImporter(
            isPresented: $showingImporter, allowedContentTypes: [.plainText],
            onCompletion: fileChosen
        )
        .sheet(isPresented: $showingPaste) {
            PasteSheet(submit: loadPasted)
        }
    }

    private func actionButton(
        _ title: String, systemImage: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: systemImage)
                Text(title)
                Spacer(minLength: 0)
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundColor(Theme.secondaryAccent)
            .padding(14)
            .timbreCard()
        }
        .buttonStyle(.plain)
    }

    // MARK: - Loading

    private func fileChosen(_ result: Result<URL, Error>) {
        beginImport()
        switch result {
        case .failure:
            reject(CorrectionImport.ReadError.unreadable)
        case .success(let url):
            // Off the main thread and coordinated (an iCloud file may need a
            // download first); the security-scoped access is balanced there.
            readGeneration += 1
            let generation = readGeneration
            CorrectionImport.readPicked(at: url, executor: Self.fileReader) { result in
                guard generation == readGeneration else { return }  // a newer pick won
                do {
                    show(try ParametricEQParser.parse(result.get()), name: url.lastPathComponent)
                } catch {
                    reject(error)
                }
            }
        }
    }

    /// Returns nil on success, or the message to show in the sheet.
    private func loadPasted(_ text: String) -> String? {
        beginImport()
        readGeneration += 1
        do {
            show(try CorrectionImport.parse(pasted: text), name: "")
            return nil
        } catch {
            return CorrectionImport.message(for: error)
        }
    }

    private func beginImport() {
        importStatus = nil
        applied = nil
    }

    private func show(_ correction: ParsedCorrection, name: String) {
        find.cancelDownload()  // an import replaces any AutoEq preview on its way
        find.clearPreview()
        imported = correction
        modelName = CorrectionImport.modelName(fromFileName: name)
        source = CorrectionImport.defaultSource
    }

    private func reject(_ error: Error) {
        imported = nil
        find.clearPreview()
        importStatus = CorrectionImport.status(for: error)
    }

    private func apply() {
        guard let shown else { return }
        let name = CorrectionImport.model(modelName)
        let outcome = model.applyCorrection(
            shown.parsed, source: CorrectionImport.source(source), model: name, rig: shown.rig)
        // Decided from the outcome alone; a later publish failure shows through
        // the model's status line.
        let after = CorrectionImport.afterApply(outcome, output: model.targetName)
        if after.clearPreview {
            imported = nil
            find.clearPreview()
        }
        applied = after.note
    }
}

/// The paste sheet. `submit` returns an error message, or nil when the text
/// was accepted (and the sheet closes). The error shows in the sheet.
private struct PasteSheet: View {
    let submit: (String) -> String?
    @Environment(\.presentationMode) private var presentation
    @State private var text = ""
    @State private var error: String?

    init(submit: @escaping (String) -> String?) {
        self.submit = submit
        // TextEditor is a UITextView before iOS 16: clear its opaque background
        // before it is created so the card shows through.
        if #unavailable(iOS 16) { UITextView.appearance().backgroundColor = .clear }
    }

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: $text)
                        .font(.system(size: 12, design: .monospaced))
                        .clearTextEditorBackground()
                        .padding(8)
                        .foregroundColor(.white)
                        .timbreCard()
                    if let error {
                        StatusLine(status: .refusal(error)) { self.error = nil }
                    }
                }
                .padding(14)
            }
            .navigationTitle("Paste text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { presentation.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Preview") {
                        error = submit(text)
                        if error == nil { presentation.wrappedValue.dismiss() }
                    }
                    .disabled(text.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

extension View {
    /// TextEditor draws an opaque background of its own: hidden with the iOS 16
    /// modifier where it exists (the UITextView appearance covers iOS 15).
    @ViewBuilder
    fileprivate func clearTextEditorBackground() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}
