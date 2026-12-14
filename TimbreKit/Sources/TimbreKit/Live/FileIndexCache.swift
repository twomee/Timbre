import Foundation
import os

/// The live `IndexCaching`: one file, `<directory>/index.cache`, holding a
/// one-line JSON header (ETag and date) and then the index bytes. One file
/// written atomically, so the ETag can never describe a different index.
/// Protected until the first unlock after boot.
///
/// Thin glue: round-trip tested in FileIndexCacheTests with a temp directory.
public final class FileIndexCache: IndexCaching {
    private struct Header: Codable {
        var etag: String?
        var fetchedAt: Date
    }

    private static let log = Logger(subsystem: "com.timbreeq", category: "autoeq-cache")
    private let file: URL

    public init(directory: URL) {
        file = directory.appendingPathComponent("index.cache", isDirectory: false)
    }

    /// `Caches/com.timbreeq.app/autoeq/`, nil if the system has no caches directory.
    public static func defaultDirectory(fileManager: FileManager = .default) -> URL? {
        fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("com.timbreeq.app/autoeq", isDirectory: true)
    }

    public func load() -> (data: Data, etag: String?, fetchedAt: Date)? {
        let contents: Data
        do {
            contents = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            Self.log.error(
                "AutoEq cache unreadable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard let newline = contents.firstIndex(of: 0x0A),
            let header = try? JSONDecoder().decode(
                Header.self, from: contents[contents.startIndex..<newline])
        else {
            Self.log.error("AutoEq cache is corrupt; ignoring it")
            return nil
        }
        return (Data(contents[(newline + 1)...]), header.etag, header.fetchedAt)
    }

    public func save(_ data: Data, etag: String?, at date: Date) {
        do {
            // JSONEncoder escapes newlines inside strings, so the header is one line.
            var contents = try JSONEncoder().encode(Header(etag: etag, fetchedAt: date))
            contents.append(0x0A)
            contents.append(data)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(
                to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Self.log.error(
                "AutoEq cache not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
