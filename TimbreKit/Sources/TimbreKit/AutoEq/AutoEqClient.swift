import Foundation

/// What search can offer right now.
public enum AutoEqIndexState: Equatable, Sendable {
    case ready([AutoEqEntry])
    /// No cached index and no network: search needs a connection once.
    case needsConnection
    /// No cached index and the download failed or was unreadable.
    case failed(String)
}

public enum AutoEqError: Error, Equatable, Sendable {
    /// The entry's path is not a safe AutoEq path; nothing was fetched.
    case invalidPath
}

/// The AutoEq index and corrections, behind `Fetching` and `IndexCaching`.
///
/// The index policy:
/// - a cached index younger than `refreshIfOlderThan` is used as is;
/// - otherwise it is refreshed with `If-None-Match`; a 304 keeps the cache
///   and restarts its 24 h;
/// - a failed, oversized or unreadable refresh keeps the last good index, so
///   search works offline once it has been downloaded; so does one with fewer
///   than half the current entries (a partial body), which is never cached;
/// - a cache dated in the future (the clock was wrong) counts as stale;
/// - concurrent callers share one refresh.
public actor AutoEqClient {
    public static let maxIndexBytes = 5 * 1024 * 1024
    public static let maxCorrectionBytes = ParametricEQParser.maxBytes
    public static let refreshInterval: TimeInterval = 86400

    private struct Snapshot {
        var entries: [AutoEqEntry]
        var etag: String?
        var fetchedAt: Date
    }

    private let fetcher: Fetching
    private let cache: IndexCaching
    private let clock: @Sendable () -> Date
    private let base: URL
    private var current: Snapshot?
    private var loadedCache = false
    private var refresh: Task<AutoEqIndexState, Never>?

    /// The number of malformed index lines skipped by the last parse.
    public private(set) var lastSkipped = 0

    public init(
        fetcher: Fetching, cache: IndexCaching,
        clock: @escaping @Sendable () -> Date = { Date() },
        base: URL = AutoEqPath.base
    ) {
        self.fetcher = fetcher
        self.cache = cache
        self.clock = clock
        self.base = base
    }

    public func entries(refreshIfOlderThan maxAge: TimeInterval = refreshInterval) async
        -> AutoEqIndexState
    {
        if let refresh { return await refresh.value }
        loadCacheOnce()
        if let current, (0..<maxAge).contains(clock().timeIntervalSince(current.fetchedAt)) {
            return .ready(current.entries)
        }
        let task = Task { await self.refreshIndex() }
        refresh = task
        let state = await task.value
        refresh = nil
        return state
    }

    public func correction(for entry: AutoEqEntry) async throws -> ParsedCorrection {
        guard AutoEqPath.isValid(entry.path) else { throw AutoEqError.invalidPath }
        let url = AutoEqPath.correctionURL(base: base, path: entry.path)
        let result = try await fetcher.fetch(
            url, etag: nil, maxBytes: Self.maxCorrectionBytes)
        guard case .data(let data, _) = result else { throw FetchError.http(304) }
        guard data.count <= Self.maxCorrectionBytes else { throw FetchError.tooLarge }
        return try ParametricEQParser.parse(data)
    }

    private func loadCacheOnce() {
        guard !loadedCache else { return }
        loadedCache = true
        guard let stored = cache.load() else { return }
        let parsed = AutoEqIndex.parse(stored.data)
        // An unreadable cache is as good as none; its ETag must not be sent.
        guard !parsed.entries.isEmpty else { return }
        lastSkipped = parsed.skipped
        current = Snapshot(entries: parsed.entries, etag: stored.etag, fetchedAt: stored.fetchedAt)
    }

    private func refreshIndex() async -> AutoEqIndexState {
        let now = clock()
        let result: FetchResult
        do {
            result = try await fetcher.fetch(
                AutoEqPath.indexURL(base: base), etag: current?.etag, maxBytes: Self.maxIndexBytes)
        } catch {
            return keepLastGood(
                or: error as? FetchError == .network
                    ? .needsConnection : .failed(Self.describe(error)))
        }

        switch result {
        case .notModified:
            guard var kept = current else { return .failed(Self.unreadable) }
            kept.fetchedAt = now
            if let stored = cache.load() {
                cache.save(stored.data, etag: kept.etag, at: now)
            } else {
                // The system purged the file: without its bytes the ETag must
                // not be sent again, so the next refresh downloads it whole.
                kept.etag = nil
            }
            current = kept
            return .ready(kept.entries)
        case .data(let data, let etag):
            guard data.count <= Self.maxIndexBytes else {
                return keepLastGood(or: .failed(Self.describe(FetchError.tooLarge)))
            }
            let parsed = AutoEqIndex.parse(data)
            guard !parsed.entries.isEmpty else { return keepLastGood(or: .failed(Self.unreadable)) }
            // A body that lost most of the index (cut short, or a proxy page
            // with a stray bullet) must not replace a good one or be cached.
            if let current, parsed.entries.count * 2 < current.entries.count {
                return .ready(current.entries)
            }
            lastSkipped = parsed.skipped
            current = Snapshot(entries: parsed.entries, etag: etag, fetchedAt: now)
            cache.save(data, etag: etag, at: now)
            return .ready(parsed.entries)
        }
    }

    private func keepLastGood(or fallback: AutoEqIndexState) -> AutoEqIndexState {
        current.map { .ready($0.entries) } ?? fallback
    }

    private static let unreadable = "The AutoEq index could not be read."

    private static func describe(_ error: Error) -> String {
        switch error as? FetchError {
        case .tooLarge: return "The AutoEq index is larger than expected."
        case .http(let status): return "AutoEq answered with HTTP \(status)."
        case .network: return "AutoEq could not be reached."
        case nil: return "AutoEq could not be reached (\(error.localizedDescription))."
        }
    }
}
