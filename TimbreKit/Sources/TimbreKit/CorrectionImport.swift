import Foundation

/// The pure parts of the Find tab's import: reading input within the size
/// limit, naming the model from a file name, and the words of every error.
/// Kept out of the views so each is tested.
public enum CorrectionImport {
    public static let defaultSource = "Imported"
    private static let fileNameSuffix = " ParametricEQ"

    /// A file that could not be read at all (not a parse problem).
    public enum ReadError: Error, Equatable {
        case unreadable

        public var message: String { "Couldn't read that file" }
    }

    /// The text shown for a parse failure, word for word from the spec.
    public static func message(for error: ParseError) -> String {
        switch error {
        case .tooLarge: return "This file is larger than 64 KB"
        case .notText: return "This isn't a text file"
        case .noFilters: return "No filters found"
        case .tooManyFilters(let count):
            return "\(count) filters is more than \(FilterBudget.limit)"
        }
    }

    /// The message for anything `readFile` or `parse` throws.
    public static func message(for error: Error) -> String {
        if let error = error as? ParseError { return message(for: error) }
        if let error = error as? ReadError { return error.message }
        return ReadError.unreadable.message
    }

    /// How the Find screen shows a failed import: a file that could not be read
    /// is a failure, input that is not a usable correction is a refusal.
    public static func status(for error: Error) -> AppStatus {
        let text = message(for: error)
        return error is ParseError ? .refusal(text) : .failure(text)
    }

    /// What the Find screen does with the result of applying.
    public struct AfterApply: Equatable {
        /// Drop the preview (the correction is stored).
        public var clearPreview: Bool
        /// The note to show, true before any publish returns.
        public var note: String?
    }

    /// Decided from the synchronous outcome only: a publish failure arrives
    /// later through the model's status, never here.
    public static func afterApply(_ outcome: AppModel.ApplyOutcome, output: String) -> AfterApply {
        switch outcome {
        case .saved:
            return AfterApply(
                clearPreview: true, note: "Saved for \(output). See it on the EQ tab")
        case .refused:
            return AfterApply(clearPreview: false, note: nil)
        }
    }

    /// "Sennheiser HD 600 ParametricEQ.txt" -> "Sennheiser HD 600".
    public static func modelName(fromFileName fileName: String) -> String {
        var name = (fileName as NSString).deletingPathExtension
        if name.hasSuffix(fileNameSuffix) { name.removeLast(fileNameSuffix.count) }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The source to store: trimmed, "Imported" when left empty, at most
    /// `TextLimits.correctionText` long.
    public static func source(_ text: String) -> String {
        let trimmed = model(text)
        return trimmed.isEmpty ? defaultSource : trimmed
    }

    /// The model name to store: trimmed, at most `TextLimits.correctionText` long.
    public static func model(_ text: String) -> String {
        TextLimits.clipped(
            text.trimmingCharacters(in: .whitespacesAndNewlines), to: TextLimits.correctionText)
    }

    /// Reads a file's bytes. The size comes from the file's attributes first,
    /// so a file over the limit is rejected without being loaded.
    public static func readFile(at url: URL) throws -> Data {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            throw ReadError.unreadable
        }
        guard let size = (attributes[.size] as? NSNumber)?.intValue else {
            throw ReadError.unreadable
        }
        guard size <= ParametricEQParser.maxBytes else { throw ParseError.tooLarge }
        do {
            // Bounded read: whatever the attributes said (a file that grew, a
            // symlink), never more than one byte past the limit is loaded.
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: ParametricEQParser.maxBytes + 1) ?? Data()
            guard data.count <= ParametricEQParser.maxBytes else { throw ParseError.tooLarge }
            return data
        } catch let error as ParseError {
            throw error
        } catch {
            throw ReadError.unreadable
        }
    }

    /// Reads a file from the document picker off the main thread and delivers
    /// the result on main. The read is coordinated (`NSFileCoordinator`), so a
    /// file in iCloud Drive that is not downloaded yet is fetched first,
    /// blocking only the background queue. The security-scoped access is
    /// opened and closed around the read, whatever happens; the size limit of
    /// `readFile` applies.
    public static func readPicked(
        at url: URL, executor: WorkExecutor,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        executor.runInBackground {
            let result = Result { try readCoordinated(at: url) }
            executor.runOnMain { completion(result) }
        }
    }

    private static func readCoordinated(at url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Data, Error> = .failure(ReadError.unreadable)
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url, options: [], error: &coordinationError
        ) { readURL in
            result = Result { try readFile(at: readURL) }
        }
        if coordinationError != nil { throw ReadError.unreadable }
        return try result.get()
    }

    public static func parse(pasted text: String) throws -> ParsedCorrection {
        // Check the byte count before building a Data copy of a huge string.
        guard text.utf8.count <= ParametricEQParser.maxBytes else { throw ParseError.tooLarge }
        return try ParametricEQParser.parse(Data(text.utf8))
    }
}
