import Foundation
import os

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
    /// This build has no AutoEq search (`AUTOEQ_SEARCH=0`); nothing was fetched.
    case disabled
}

/// The AutoEq index and corrections, behind `Fetching` and `IndexCaching`.
///
/// The index policy:
/// - a cached index younger than `refreshIfOlderThan` is used as is;
/// - otherwise it is refreshed with `If-None-Match`; a 304 keeps the cache
///   and restarts its 24 h;
/// - a failed, oversized or unreadable refresh keeps the last good index, so
///   search works offline once it has been downloaded. A body is cached only
///   once it is complete (the fetcher rejects a short body), within the size
///   limit and parses to at least one entry; a smaller valid index is
///   accepted, since AutoEq may legitimately prune it;
/// - a cache dated in the future (the clock was wrong) counts as stale, and a
///   negative `refreshIfOlderThan` means 0 (always refresh);
/// - concurrent callers share one refresh;
/// - a failed refresh (network or HTTP error, oversized or unreadable body)
///   starts a 5-minute back-off: until it ends, `entries` answers with the
///   last good index, or the same failure, without a request. So no caller,
///   however often it asks, can turn a persistent failure into a download
///   loop. The back-off is in memory only; a relaunch may try at once. Only
///   an explicit retry by the user (`ignoringBackOff`) skips it; a refresh
///   already running is still shared, and a failed retry re-arms it.
///
/// Every parse logs its count of skipped lines (never the lines), so upstream
/// format drift shows in the log.
public actor AutoEqClient: AutoEqLoading {
    public static let maxIndexBytes = 5 * 1024 * 1024
    public static let maxCorrectionBytes = ParametricEQParser.maxBytes
    public static let refreshInterval: TimeInterval = 86400
    public static let retryBackOff: TimeInterval = 300

    private static let log = Logger(subsystem: "com.timbreeq", category: "autoeq")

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
    /// The last failed refresh: when, and what it answered.
    private var lastFailure: (at: Date, state: AutoEqIndexState)?
    private let logSkipped: @Sendable (Int) -> Void

    /// The number of malformed index lines skipped by the last parse.
    public private(set) var lastSkipped = 0

    public init(
        fetcher: Fetching, cache: IndexCaching,
        clock: @escaping @Sendable () -> Date = { Date() },
        base: URL = AutoEqPath.base,
        logSkipped: @escaping @Sendable (Int) -> Void = AutoEqClient.logSkippedLines
    ) {
        self.logSkipped = logSkipped
        self.fetcher = fetcher
        self.cache = cache
        self.clock = clock
        self.base = base
    }

    public func entries(
        refreshIfOlderThan maxAge: TimeInterval = refreshInterval, ignoringBackOff: Bool = false
    ) async -> AutoEqIndexState {
        if let refresh { return await refresh.value }
        loadCacheOnce()
        if let current {
            let age = clock().timeIntervalSince(current.fetchedAt)
            if age >= 0, age < max(maxAge, 0) { return .ready(current.entries) }
        }
        if !ignoringBackOff, let failure = lastFailure {
            // A clock set backwards ends the back-off rather than extending it.
            let since = clock().timeIntervalSince(failure.at)
            if since >= 0, since < Self.retryBackOff { return keepLastGood(or: failure.state) }
        }
        let task = Task { await self.refreshIndex() }
        refresh = task
        let state = await task.value
        refresh = nil
        return state
    }

    /// The index already on this device (memory or the cache file), never
    /// fetched: for the credits, which must not cost a request. Empty when
    /// there is none.
    public func cachedEntries() -> [AutoEqEntry] {
        loadCacheOnce()
        return current?.entries ?? []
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
        let parsed = parse(stored.data)
        // An unreadable cache is as good as none; its ETag must not be sent.
        guard !parsed.entries.isEmpty else { return }
        lastSkipped = parsed.skipped
        current = Snapshot(entries: parsed.entries, etag: stored.etag, fetchedAt: stored.fetchedAt)
    }

    private func refreshIndex() async -> AutoEqIndexState {
        switch await fetchIndex() {
        case .success(let entries):
            lastFailure = nil
            return .ready(entries)
        case .failure(let failure):
            lastFailure = (clock(), failure.state)
            return keepLastGood(or: failure.state)
        }
    }

    /// Why a refresh failed: what to answer when there is no last good index.
    private struct RefreshFailure: Error {
        let state: AutoEqIndexState
        static func failed(_ message: String) -> RefreshFailure { .init(state: .failed(message)) }
    }

    /// One refresh: the new (or kept, on 304) entries, or why it failed.
    private func fetchIndex() async -> Result<[AutoEqEntry], RefreshFailure> {
        let now = clock()
        let result: FetchResult
        do {
            result = try await fetcher.fetch(
                AutoEqPath.indexURL(base: base), etag: current?.etag, maxBytes: Self.maxIndexBytes)
        } catch {
            return .failure(
                error as? FetchError == .network
                    ? RefreshFailure(state: .needsConnection) : .failed(Self.describe(error)))
        }

        switch result {
        case .notModified:
            guard var kept = current else { return .failure(.failed(Self.unreadable)) }
            kept.fetchedAt = now
            if let stored = cache.load() {
                cache.save(stored.data, etag: kept.etag, at: now)
            } else {
                // The system purged the file: without its bytes the ETag must
                // not be sent again, so the next refresh downloads it whole.
                kept.etag = nil
            }
            current = kept
            return .success(kept.entries)
        case .data(let data, let etag):
            guard data.count <= Self.maxIndexBytes else {
                return .failure(.failed(Self.describe(FetchError.tooLarge)))
            }
            let parsed = parse(data)
            guard !parsed.entries.isEmpty else { return .failure(.failed(Self.unreadable)) }
            lastSkipped = parsed.skipped
            current = Snapshot(entries: parsed.entries, etag: etag, fetchedAt: now)
            cache.save(data, etag: etag, at: now)
            return .success(parsed.entries)
        }
    }

    private func parse(_ data: Data) -> (entries: [AutoEqEntry], skipped: Int) {
        let parsed = AutoEqIndex.parse(data)
        logSkipped(parsed.skipped)
        return parsed
    }

    public static let logSkippedLines: @Sendable (Int) -> Void = { skipped in
        log.info("AutoEq index parsed; \(skipped, privacy: .public) malformed lines skipped")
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
