import Foundation

/// The answer to a (possibly conditional) GET.
public enum FetchResult: Equatable, Sendable {
    /// 304: the ETag sent still matches.
    case notModified
    /// 200, with the body and the response's ETag, if any.
    case data(Data, etag: String?)
}

public enum FetchError: Error, Equatable, Sendable {
    /// The body is larger than the `maxBytes` asked for.
    case tooLarge
    /// Any status other than 200 or 304 (redirects included).
    case http(Int)
    /// No usable response: offline, timed out, connection lost.
    case network
}

/// An HTTPS GET. The live one is `URLSessionFetcher`; tests script replies.
public protocol Fetching: Sendable {
    /// Fetches `url`, sending `If-None-Match: etag` when one is given, and
    /// fails with `FetchError.tooLarge` once the body exceeds `maxBytes`.
    func fetch(_ url: URL, etag: String?, maxBytes: Int) async throws -> FetchResult
}

/// Where the last good index is kept between launches. The live one is
/// `FileIndexCache`.
public protocol IndexCaching: Sendable {
    func load() -> (data: Data, etag: String?, fetchedAt: Date)?
    func save(_ data: Data, etag: String?, at: Date)
}

/// What Find needs from AutoEq: the index and one correction. The live one is
/// `AutoEqClient`; `FindModel` tests script it.
public protocol AutoEqLoading: Sendable {
    /// The index, refreshed when older than `maxAge` (see `AutoEqClient`).
    /// `ignoringBackOff` is for the user's own "Try again" only: automatic
    /// callers must leave the failure back-off in force.
    func entries(refreshIfOlderThan maxAge: TimeInterval, ignoringBackOff: Bool) async
        -> AutoEqIndexState
    /// The index already on this device, with no request.
    func cachedEntries() async -> [AutoEqEntry]
    /// Downloads and parses one model's correction.
    func correction(for entry: AutoEqEntry) async throws -> ParsedCorrection
}
