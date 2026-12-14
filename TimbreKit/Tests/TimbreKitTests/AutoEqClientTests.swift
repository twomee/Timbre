import XCTest

@testable import TimbreKit

/// A scripted `Fetching`: answers each request with the next queued reply and
/// records what was asked. It ignores `maxBytes` on purpose, so the client's
/// own size checks are what the tests exercise.
final class FakeFetcher: Fetching, @unchecked Sendable {
    struct Request: Equatable {
        var url: URL
        var etag: String?
        var maxBytes: Int
    }

    private let lock = NSLock()
    private var replies: [Result<FetchResult, Error>]
    private var recorded: [Request] = []

    init(_ replies: [Result<FetchResult, Error>] = []) { self.replies = replies }

    var requests: [Request] { lock.withLock { recorded } }

    func fetch(_ url: URL, etag: String?, maxBytes: Int) async throws -> FetchResult {
        let reply: Result<FetchResult, Error>? = lock.withLock {
            recorded.append(Request(url: url, etag: etag, maxBytes: maxBytes))
            return replies.isEmpty ? nil : replies.removeFirst()
        }
        guard let reply else { throw FetchError.network }
        return try reply.get()
    }
}

/// An in-memory `IndexCaching`.
final class FakeIndexCache: IndexCaching, @unchecked Sendable {
    typealias Stored = (data: Data, etag: String?, fetchedAt: Date)
    private let lock = NSLock()
    private var stored: Stored?
    private(set) var saves = 0

    init(_ stored: Stored? = nil) { self.stored = stored }

    var current: Stored? { lock.withLock { stored } }

    func load() -> Stored? { lock.withLock { stored } }

    func save(_ data: Data, etag: String?, at date: Date) {
        lock.withLock {
            stored = (data, etag, date)
            saves += 1
        }
    }
}

/// A settable wall clock.
final class FakeWallClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ value: Date) { self.value = value }
    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

final class AutoEqClientTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let indexURL = URL(
        string: "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/INDEX.md")!
    private let goodIndex = Data(AutoEqFixtures.index.utf8)
    private let newerIndex = Data(
        "- [Fresh](./Lab/Fresh) by Lab\n- [Fresh Two](./Lab/Fresh%20Two) by Lab\n".utf8)
    private let fresh = ["Fresh", "Fresh Two"]
    private let maxIndex = 5 * 1024 * 1024

    private func client(
        _ fetcher: FakeFetcher, _ cache: FakeIndexCache, _ clock: FakeWallClock
    ) -> AutoEqClient {
        AutoEqClient(fetcher: fetcher, cache: cache, clock: { clock.now })
    }

    private func names(_ state: AutoEqIndexState) -> [String]? {
        if case .ready(let entries) = state { return entries.map(\.name) }
        return nil
    }

    func testClientUsesCacheWhenFresh() async {
        let fetcher = FakeFetcher()
        let cache = FakeIndexCache((goodIndex, "\"v1\"", start))
        let clock = FakeWallClock(start.addingTimeInterval(86_399))
        let state = await client(fetcher, cache, clock).entries()
        XCTAssertEqual(names(state), ["Zeta One", "Zeta Two", "Zeta Three"])
        XCTAssertEqual(fetcher.requests, [], "no fetch within 24 h")
    }

    func testClientFetchesWhenStaleAndSavesTheETag() async {
        let fetcher = FakeFetcher([.success(.data(newerIndex, etag: "\"v2\""))])
        let cache = FakeIndexCache((goodIndex, "\"v1\"", start))
        let clock = FakeWallClock(start.addingTimeInterval(86_400))
        let state = await client(fetcher, cache, clock).entries()
        XCTAssertEqual(names(state), fresh)
        XCTAssertEqual(
            fetcher.requests, [.init(url: indexURL, etag: "\"v1\"", maxBytes: maxIndex)])
        XCTAssertEqual(cache.current?.data, newerIndex)
        XCTAssertEqual(cache.current?.etag, "\"v2\"")
        XCTAssertEqual(cache.current?.fetchedAt, clock.now)
    }

    func testClientSendsETagAndKeepsCacheOn304() async {
        let fetcher = FakeFetcher([.success(.notModified)])
        let cache = FakeIndexCache((goodIndex, "\"v1\"", start))
        let clock = FakeWallClock(start.addingTimeInterval(90_000))
        let client = client(fetcher, cache, clock)
        let state = await client.entries()
        XCTAssertEqual(names(state), ["Zeta One", "Zeta Two", "Zeta Three"])
        XCTAssertEqual(fetcher.requests.map(\.etag), ["\"v1\""])
        // The data and ETag stay; only the date moves, so the next 24 h need no request.
        XCTAssertEqual(cache.current?.data, goodIndex)
        XCTAssertEqual(cache.current?.etag, "\"v1\"")
        XCTAssertEqual(cache.current?.fetchedAt, clock.now)
        clock.now = clock.now.addingTimeInterval(3_600)
        _ = await client.entries()
        XCTAssertEqual(fetcher.requests.count, 1)
    }

    func testClientKeepsLastGoodOnHTTPErrorOrUnparseable() async {
        let oversized = Data(count: maxIndex + 1)
        let failures: [Result<FetchResult, Error>] = [
            .failure(FetchError.http(503)),
            .failure(FetchError.network),
            .failure(FetchError.tooLarge),
            .success(.data(Data("<html>rate limited</html>".utf8), etag: "\"bad\"")),
            .success(.data(Data([0xFF, 0xFE, 0x00]), etag: "\"bad\"")),
            .success(.data(oversized, etag: "\"bad\"")),
        ]
        for failure in failures {
            let fetcher = FakeFetcher([failure])
            let cache = FakeIndexCache((goodIndex, "\"v1\"", start))
            let clock = FakeWallClock(start.addingTimeInterval(2 * 86_400))
            let state = await client(fetcher, cache, clock).entries()
            XCTAssertEqual(names(state), ["Zeta One", "Zeta Two", "Zeta Three"], "\(failure)")
            XCTAssertEqual(fetcher.requests.count, 1)
            XCTAssertEqual(cache.current?.data, goodIndex, "the last good index is kept")
            XCTAssertEqual(cache.current?.etag, "\"v1\"")
            XCTAssertEqual(cache.saves, 0)
        }
    }

    func testClientNeedsConnectionWithoutCache() async {
        let fetcher = FakeFetcher([.failure(FetchError.network)])
        let state = await client(fetcher, FakeIndexCache(), FakeWallClock(start)).entries()
        XCTAssertEqual(state, .needsConnection)
        XCTAssertEqual(fetcher.requests, [.init(url: indexURL, etag: nil, maxBytes: maxIndex)])
    }

    func testClientFailsWithoutCacheOnHTTPErrorOrUnreadableIndex() async {
        let replies: [Result<FetchResult, Error>] = [
            .failure(FetchError.http(500)),
            .failure(FetchError.tooLarge),
            .success(.data(Data("nothing here".utf8), etag: nil)),
            .success(.notModified),
            .failure(URLError(.badServerResponse)),
        ]
        for reply in replies {
            let cache = FakeIndexCache()
            let state = await client(FakeFetcher([reply]), cache, FakeWallClock(start))
                .entries()
            guard case .failed(let message) = state else {
                return XCTFail("\(reply) gave \(state)")
            }
            XCTAssertFalse(message.isEmpty)
            XCTAssertEqual(cache.saves, 0)
        }
    }

    func testClientIgnoresAnUnreadableCache() async {
        let fetcher = FakeFetcher([.success(.data(newerIndex, etag: "\"v2\""))])
        let cache = FakeIndexCache((Data("garbage".utf8), "\"v1\"", start))
        let state = await client(fetcher, cache, FakeWallClock(start)).entries()
        XCTAssertEqual(names(state), fresh)
        XCTAssertEqual(fetcher.requests.map(\.etag), [nil], "no ETag for a cache it cannot read")
    }

    func testClientParsesTheCacheOnce() async {
        let fetcher = FakeFetcher()
        let cache = FakeIndexCache((goodIndex, nil, start))
        let client = client(fetcher, cache, FakeWallClock(start))
        _ = await client.entries()
        cache.save(newerIndex, etag: nil, at: start)
        // The parsed index is held in memory; the cache is read only at first use.
        let state = await client.entries()
        XCTAssertEqual(names(state), ["Zeta One", "Zeta Two", "Zeta Three"])
    }

    func testClientSharesOneRefreshBetweenConcurrentCallers() async {
        let fetcher = FakeFetcher([.success(.data(newerIndex, etag: nil))])
        let client = client(fetcher, FakeIndexCache(), FakeWallClock(start))
        async let first = client.entries()
        async let second = client.entries()
        let states = await [first, second]
        XCTAssertEqual(states.map(names), [fresh, fresh])
        XCTAssertEqual(fetcher.requests.count, 1)
    }

    func testCorrectionFetchesTheModelFile() async throws {
        let text = "Preamp: -3 dB\nFilter 1: ON PK Fc 100 Hz Gain -2 dB Q 1\n"
        let fetcher = FakeFetcher([.success(.data(Data(text.utf8), etag: "\"c\""))])
        let client = client(fetcher, FakeIndexCache(), FakeWallClock(start))
        let entry = AutoEqEntry(
            name: "Zeta One", source: "Lab Alpha", rig: "rig",
            path: ["Lab Alpha", "rig x", "Zeta One"])
        let parsed = try await client.correction(for: entry)
        XCTAssertEqual(parsed.preampDb, -3)
        XCTAssertEqual(parsed.filters.count, 1)
        XCTAssertEqual(
            fetcher.requests,
            [
                .init(
                    url: URL(
                        string: "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/"
                            + "results/Lab%20Alpha/rig%20x/Zeta%20One/Zeta%20One%20ParametricEQ.txt"
                    )!,
                    etag: nil, maxBytes: 65536)
            ])
    }

    func testCorrectionRejectsOver64KB() async {
        let fetcher = FakeFetcher([.success(.data(Data(count: 65537), etag: nil))])
        let client = client(fetcher, FakeIndexCache(), FakeWallClock(start))
        let entry = AutoEqEntry(name: "M", source: "S", rig: nil, path: ["S", "M"])
        do {
            _ = try await client.correction(for: entry)
            XCTFail("an oversized correction was accepted")
        } catch {
            XCTAssertEqual(error as? FetchError, .tooLarge)
        }
        XCTAssertEqual(fetcher.requests.map(\.maxBytes), [65536])
    }

    func testCorrectionRejectsAnInvalidPathWithoutFetching() async {
        let fetcher = FakeFetcher()
        let client = client(fetcher, FakeIndexCache(), FakeWallClock(start))
        for path in [["S", ".."], ["S"], ["S", "a/b"], ["S", ""], ["a", "b", "c", "d"]] {
            let entry = AutoEqEntry(name: "M", source: "S", rig: nil, path: path)
            do {
                _ = try await client.correction(for: entry)
                XCTFail("\(path) was fetched")
            } catch {
                XCTAssertEqual(error as? AutoEqError, .invalidPath)
            }
        }
        XCTAssertEqual(fetcher.requests, [])
    }

    func testCorrectionPassesFailuresThrough() async {
        let entry = AutoEqEntry(name: "M", source: "S", rig: nil, path: ["S", "M"])
        let cases: [(Result<FetchResult, Error>, (Error) -> Bool)] = [
            (.failure(FetchError.http(404)), { $0 as? FetchError == .http(404) }),
            (.success(.notModified), { $0 as? FetchError == .http(304) }),
            (
                .success(.data(Data("no filters".utf8), etag: nil)),
                { $0 as? ParseError == .noFilters }
            ),
        ]
        for (reply, check) in cases {
            let client = client(FakeFetcher([reply]), FakeIndexCache(), FakeWallClock(start))
            do {
                _ = try await client.correction(for: entry)
                XCTFail("\(reply) succeeded")
            } catch {
                XCTAssertTrue(check(error), "\(reply) threw \(error)")
            }
        }
    }

    func testIndexRejectsOver5MB() async {
        let fetcher = FakeFetcher([.success(.data(Data(count: maxIndex + 1), etag: nil))])
        let state = await client(fetcher, FakeIndexCache(), FakeWallClock(start)).entries()
        guard case .failed = state else { return XCTFail("got \(state)") }
        XCTAssertEqual(fetcher.requests.map(\.maxBytes), [maxIndex])
    }

    func testIndexAcceptsExactly5MB() async {
        var data = Data("- [Edge](./Lab/Edge) by Lab\n".utf8)
        data.append(Data(repeating: 0x0A, count: maxIndex - data.count))
        XCTAssertEqual(data.count, maxIndex)
        let cache = FakeIndexCache()
        let state = await client(
            FakeFetcher([.success(.data(data, etag: nil))]), cache, FakeWallClock(start)
        ).entries()
        XCTAssertEqual(names(state), ["Edge"])
        XCTAssertEqual(cache.current?.data.count, maxIndex)
    }

    func testCorrectionAcceptsExactly64KB() async throws {
        var data = Data("Filter 1: ON PK Fc 100 Hz Gain -2 dB Q 1\n".utf8)
        data.append(Data(repeating: 0x0A, count: 65536 - data.count))
        let client = client(
            FakeFetcher([.success(.data(data, etag: nil))]), FakeIndexCache(), FakeWallClock(start))
        let entry = AutoEqEntry(name: "M", source: "S", rig: nil, path: ["S", "M"])
        let parsed = try await client.correction(for: entry)
        XCTAssertEqual(parsed.filters.count, 1)
    }

    func testCacheDatedInTheFutureIsStale() async {
        let fetcher = FakeFetcher([.success(.notModified)])
        let cache = FakeIndexCache((goodIndex, "\"v1\"", start.addingTimeInterval(365 * 86_400)))
        let state = await client(fetcher, cache, FakeWallClock(start)).entries()
        XCTAssertEqual(names(state), ["Zeta One", "Zeta Two", "Zeta Three"])
        XCTAssertEqual(fetcher.requests.count, 1, "a wrong clock must not freeze the index")
        XCTAssertEqual(cache.current?.fetchedAt, start)
    }

    func testNotModifiedAfterTheCacheFileWasPurged() async {
        // The cache is read once at first use; then iOS purges the file, so the
        // 304 finds no bytes to re-save.
        let fetcher = FakeFetcher([
            .success(.notModified), .success(.data(newerIndex, etag: "\"v2\"")),
        ])
        let clock = FakeWallClock(start.addingTimeInterval(2 * 86_400))
        let client = AutoEqClient(
            fetcher: fetcher, cache: EmptyingCache(goodIndex, "\"v1\"", start),
            clock: { clock.now })
        let kept = await client.entries()
        XCTAssertEqual(names(kept), ["Zeta One", "Zeta Two", "Zeta Three"])
        // Within 24 h of that 304: no further request.
        clock.now = clock.now.addingTimeInterval(3_600)
        _ = await client.entries()
        XCTAssertEqual(fetcher.requests.count, 1)
        // After 24 h: a full download, without the ETag whose bytes are gone.
        clock.now = clock.now.addingTimeInterval(86_400)
        let refreshed = await client.entries()
        XCTAssertEqual(names(refreshed), fresh)
        XCTAssertEqual(fetcher.requests.map(\.etag), ["\"v1\"", nil])
    }

    func testSmallerValidIndexIsAccepted() async {
        // AutoEq may prune: a complete body with fewer entries replaces the old one.
        let smaller = Data("- [Solo](./Lab/Solo) by Lab\n".utf8)
        let fetcher = FakeFetcher([.success(.data(smaller, etag: "\"v2\""))])
        let cache = FakeIndexCache((goodIndex, "\"v1\"", start))
        let clock = FakeWallClock(start.addingTimeInterval(86_400))
        let client = client(fetcher, cache, clock)
        let state = await client.entries()
        XCTAssertEqual(names(state), ["Solo"])
        XCTAssertEqual(cache.current?.data, smaller)
        XCTAssertEqual(cache.current?.etag, "\"v2\"")
        // And it counts as fresh: no request for the next 24 h.
        clock.now = clock.now.addingTimeInterval(3_600)
        _ = await client.entries()
        XCTAssertEqual(fetcher.requests.count, 1)
    }

    func testNegativeMaxAgeMeansAlwaysRefresh() async {
        let fetcher = FakeFetcher([.success(.notModified)])
        let cache = FakeIndexCache((goodIndex, "\"v1\"", start))
        let state = await client(fetcher, cache, FakeWallClock(start))
            .entries(refreshIfOlderThan: -1)
        XCTAssertEqual(names(state), ["Zeta One", "Zeta Two", "Zeta Three"])
        XCTAssertEqual(fetcher.requests.count, 1)
    }

    // MARK: - Back-off after a failed refresh (R5) and the skipped-line log (R4)

    func testFailedRefreshWithoutCacheBacksOffFiveMinutes() async {
        let fetcher = FakeFetcher([
            .failure(FetchError.network), .success(.data(newerIndex, etag: nil)),
        ])
        let clock = FakeWallClock(start)
        let client = client(fetcher, FakeIndexCache(), clock)
        let first = await client.entries()
        XCTAssertEqual(first, .needsConnection)
        clock.now = start.addingTimeInterval(299)
        let during = await client.entries()
        XCTAssertEqual(during, .needsConnection, "the same answer, without a request")
        XCTAssertEqual(fetcher.requests.count, 1)
        clock.now = start.addingTimeInterval(300)
        let after = await client.entries()
        XCTAssertEqual(names(after), fresh)
        XCTAssertEqual(fetcher.requests.count, 2)
    }

    func testFailedRefreshServesLastGoodDuringBackOff() async {
        let replies: [Result<FetchResult, Error>] = [
            .failure(FetchError.http(503)),
            .failure(FetchError.tooLarge),
            .success(.data(Data("nothing here".utf8), etag: "\"bad\"")),
        ]
        for reply in replies {
            let fetcher = FakeFetcher([reply])
            let cache = FakeIndexCache((goodIndex, "\"v1\"", start))
            let clock = FakeWallClock(start.addingTimeInterval(2 * 86_400))
            let client = client(fetcher, cache, clock)
            _ = await client.entries()
            clock.now = clock.now.addingTimeInterval(60)
            let state = await client.entries()
            XCTAssertEqual(names(state), ["Zeta One", "Zeta Two", "Zeta Three"], "\(reply)")
            XCTAssertEqual(fetcher.requests.count, 1, "no request during the back-off: \(reply)")
        }
    }

    func testFailedRefreshKeepsItsMessageDuringBackOff() async {
        let fetcher = FakeFetcher([.failure(FetchError.http(500))])
        let clock = FakeWallClock(start)
        let client = client(fetcher, FakeIndexCache(), clock)
        let first = await client.entries()
        clock.now = start.addingTimeInterval(10)
        let second = await client.entries()
        guard case .failed = first else { return XCTFail("got \(first)") }
        XCTAssertEqual(second, first)
        XCTAssertEqual(fetcher.requests.count, 1)
    }

    func testBackOffEndsIfTheClockGoesBackwards() async {
        let fetcher = FakeFetcher([.failure(FetchError.network), .failure(FetchError.network)])
        let clock = FakeWallClock(start)
        let client = client(fetcher, FakeIndexCache(), clock)
        _ = await client.entries()
        clock.now = start.addingTimeInterval(-3_600)
        _ = await client.entries()
        XCTAssertEqual(fetcher.requests.count, 2, "a clock set back must not extend the back-off")
    }

    func testSuccessfulRefreshClearsTheBackOff() async {
        let fetcher = FakeFetcher([
            .failure(FetchError.network), .success(.data(newerIndex, etag: nil)),
        ])
        let clock = FakeWallClock(start)
        let client = client(fetcher, FakeIndexCache(), clock)
        _ = await client.entries()
        clock.now = start.addingTimeInterval(300)
        _ = await client.entries()
        // A later forced refresh is not held back by the old failure.
        let forced = await client.entries(refreshIfOlderThan: -1)
        XCTAssertEqual(names(forced), fresh)
        XCTAssertEqual(fetcher.requests.count, 3)
    }

    func testRetryDuringBackOffMakesExactlyOneRequest() async {
        let fetcher = FakeFetcher([
            .failure(FetchError.network), .success(.data(newerIndex, etag: nil)),
        ])
        let clock = FakeWallClock(start)
        let client = client(fetcher, FakeIndexCache(), clock)
        _ = await client.entries()
        clock.now = start.addingTimeInterval(30)
        let retried = await client.entries(ignoringBackOff: true)
        XCTAssertEqual(names(retried), fresh)
        XCTAssertEqual(fetcher.requests.count, 2)
    }

    func testOpenDuringBackOffMakesNoRequest() async {
        let fetcher = FakeFetcher([.failure(FetchError.network)])
        let clock = FakeWallClock(start)
        let client = client(fetcher, FakeIndexCache(), clock)
        _ = await client.entries()
        clock.now = start.addingTimeInterval(30)
        _ = await client.entries(ignoringBackOff: false)
        XCTAssertEqual(fetcher.requests.count, 1)
    }

    func testFailedRetryRearmsTheBackOff() async {
        let fetcher = FakeFetcher([.failure(FetchError.network), .failure(FetchError.network)])
        let clock = FakeWallClock(start)
        let client = client(fetcher, FakeIndexCache(), clock)
        _ = await client.entries()
        clock.now = start.addingTimeInterval(200)
        _ = await client.entries(ignoringBackOff: true)
        // 5 minutes from the retry, not from the first failure.
        clock.now = start.addingTimeInterval(450)
        _ = await client.entries()
        XCTAssertEqual(fetcher.requests.count, 2, "the failed retry re-armed the back-off")
    }

    func testRetryWhileARefreshIsInFlightSharesIt() async {
        let fetcher = FakeFetcher([.success(.data(newerIndex, etag: nil))])
        let client = client(fetcher, FakeIndexCache(), FakeWallClock(start))
        async let first = client.entries()
        async let retry = client.entries(ignoringBackOff: true)
        let states = await [first, retry]
        XCTAssertEqual(states.map(names), [fresh, fresh])
        XCTAssertEqual(fetcher.requests.count, 1)
    }

    func testSkippedCountIsLoggedOncePerParse() async {
        let withBad = Data(
            "- [Fresh](./Lab/Fresh) by Lab\n- [Bad](./Lab/..) by Lab\n- [Worse]() by Lab\n".utf8)
        let fetcher = FakeFetcher([.success(.data(withBad, etag: nil))])
        let cache = FakeIndexCache((newerIndex, nil, start))
        let clock = FakeWallClock(start)
        let logged = LockedList<Int>()
        let client = AutoEqClient(
            fetcher: fetcher, cache: cache, clock: { clock.now },
            logSkipped: { logged.append($0) })
        _ = await client.entries()  // parses the cache: 0 skipped
        _ = await client.entries()  // fresh: no parse, nothing logged
        clock.now = start.addingTimeInterval(86_400)
        _ = await client.entries()  // a refresh: 2 skipped
        XCTAssertEqual(logged.items, [0, 2])
        let skipped = await client.lastSkipped
        XCTAssertEqual(skipped, 2)
    }

    func testCachedEntriesNeverFetch() async {
        let fetcher = FakeFetcher()
        let stale = FakeIndexCache((goodIndex, "\"v1\"", start))
        let clock = FakeWallClock(start.addingTimeInterval(10 * 86_400))
        let cached = await client(fetcher, stale, clock).cachedEntries()
        XCTAssertEqual(cached.map(\.name), ["Zeta One", "Zeta Two", "Zeta Three"])
        let none = await client(fetcher, FakeIndexCache(), clock).cachedEntries()
        XCTAssertEqual(none, [])
        XCTAssertEqual(fetcher.requests, [])
    }
}

/// A thread-safe list, for callbacks that may run off the test's thread.
final class LockedList<Element>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Element] = []
    var items: [Element] { lock.withLock { stored } }
    func append(_ item: Element) { lock.withLock { stored.append(item) } }
}

/// A cache whose file disappears after the first read, as when iOS purges Caches.
final class EmptyingCache: IndexCaching, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (data: Data, etag: String?, fetchedAt: Date)?

    init(_ data: Data, _ etag: String?, _ date: Date) { stored = (data, etag, date) }

    func load() -> (data: Data, etag: String?, fetchedAt: Date)? {
        lock.withLock {
            defer { stored = nil }
            return stored
        }
    }

    func save(_ data: Data, etag: String?, at: Date) {}
}
