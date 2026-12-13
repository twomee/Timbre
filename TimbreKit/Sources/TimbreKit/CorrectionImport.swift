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

    /// "Sennheiser HD 600 ParametricEQ.txt" -> "Sennheiser HD 600".
    public static func modelName(fromFileName fileName: String) -> String {
        var name = (fileName as NSString).deletingPathExtension
        if name.hasSuffix(fileNameSuffix) { name.removeLast(fileNameSuffix.count) }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The source to store: trimmed, "Imported" when left empty.
    public static func source(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultSource : trimmed
    }

    public static func model(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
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
            let data = try Data(contentsOf: url)
            // The file may have grown between the check and the read.
            guard data.count <= ParametricEQParser.maxBytes else { throw ParseError.tooLarge }
            return data
        } catch let error as ParseError {
            throw error
        } catch {
            throw ReadError.unreadable
        }
    }

    public static func parse(pasted text: String) throws -> ParsedCorrection {
        // Check the byte count before building a Data copy of a huge string.
        guard text.utf8.count <= ParametricEQParser.maxBytes else { throw ParseError.tooLarge }
        return try ParametricEQParser.parse(Data(text.utf8))
    }
}
