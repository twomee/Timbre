import XCTest

@testable import TimbreKit

/// A scripted `AutoEqLoading`. `entries` answers with `state`; `correction`
/// answers at once, or, when `holdDownloads` is set, waits until the test
/// calls `release`. A held download ignores cancellation on purpose (as a
/// response already on its way would), so the tests see that a late answer
/// is dropped, and records that it was cancelled.
final class FakeAutoEqLoader: AutoEqLoading, @unchecked Sendable {
    private let lock = NSLock()
    private var _state: AutoEqIndexState
    private var _entriesCalls = 0
    private var _cachedCalls = 0
    private var _downloads: [String] = []
    private var _cancelled: [String] = []
    private var held: [String: CheckedContinuation<ParsedCorrection, Error>] = [:]
    var holdDownloads = false
    var correctionResult: Result<ParsedCorrection, Error> = .success(FindModelTests.parsed)

    init(_ state: AutoEqIndexState) { _state = state }

    var state: AutoEqIndexState {
        get { lock.withLock { _state } }
        set { lock.withLock { _state = newValue } }
    }
    var entriesCalls: Int { lock.withLock { _entriesCalls } }
    var cachedCalls: Int { lock.withLock { _cachedCalls } }
    var downloads: [String] { lock.withLock { _downloads } }
    var cancelled: [String] { lock.withLock { _cancelled } }
    var heldNames: [String] { lock.withLock { Array(held.keys) } }

    func entries(refreshIfOlderThan maxAge: TimeInterval) async -> AutoEqIndexState {
        lock.withLock {
            _entriesCalls += 1
            return _state
        }
    }

    func cachedEntries() async -> [AutoEqEntry] {
        lock.withLock {
            _cachedCalls += 1
            if case .ready(let entries) = _state { return entries }
            return []
        }
    }

    func correction(for entry: AutoEqEntry) async throws -> ParsedCorrection {
        lock.withLock { _downloads.append(entry.name) }
        guard holdDownloads else { return try correctionResult.get() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { held[entry.name] = continuation }
            }
        } onCancel: {
            lock.withLock { _cancelled.append(entry.name) }
        }
    }

    func release(_ name: String, with result: ParsedCorrection = FindModelTests.parsed) {
        let continuation = lock.withLock { held.removeValue(forKey: name) }
        continuation?.resume(returning: result)
    }
}

final class FakeSearchSetting: AutoEqSearchSetting {
    var isEnabled: Bool
    init(_ isEnabled: Bool) { self.isEnabled = isEnabled }
}

@MainActor
final class FindModelTests: XCTestCase {
    nonisolated static let parsed = ParsedCorrection(
        preampDb: -4, filters: [EQFilter(type: .peak, freq: 100, gain: -2, q: 1)])
    private let entries = [
        AutoEqEntry(
            name: "Zeta One", source: "crinacle", rig: "711", path: ["crinacle", "711", "Zeta One"]),
        AutoEqEntry(
            name: "Zeta Two", source: "oratory1990", rig: nil, path: ["oratory1990", "Zeta Two"]),
        AutoEqEntry(
            name: "Alpha Zeta", source: "crinacle", rig: "GRAS",
            path: ["crinacle", "GRAS", "Alpha Zeta"]),
        AutoEqEntry(
            name: "Beta", source: "Bench", rig: nil, path: ["Bench", "Beta"]),
    ]

    private var loader: FakeAutoEqLoader!
    private var setting: FakeSearchSetting!
    private var executor: ManualExecutor!
    private var clock: ManualClock!

    override func setUp() async throws {
        loader = FakeAutoEqLoader(.ready(entries))
        setting = FakeSearchSetting(true)
        executor = ManualExecutor()
        clock = ManualClock()
    }

    private func makeModel() -> FindModel {
        FindModel(loader: loader, setting: setting, executor: executor, scheduler: clock)
    }

    /// A model that has opened and loaded the entries.
    private func openedModel() async -> FindModel {
        let model = makeModel()
        await model.open()?.value
        return model
    }

    /// Lets a just-started task run until the fake holds its download.
    private func waitUntilHeld(_ name: String) async {
        for _ in 0..<1000 where !loader.heldNames.contains(name) { await Task.yield() }
        XCTAssertTrue(loader.heldNames.contains(name), "\(name) never started")
    }

    // MARK: - Search

    func testQueryDebouncedAndLatestWins() async {
        let model = await openedModel()
        XCTAssertEqual(model.state, .ready)

        model.query = "z"
        clock.advance(by: 0.1)
        model.query = "zeta"
        clock.advance(by: 0.149)
        XCTAssertTrue(executor.background.isEmpty, "nothing runs before 150 ms of quiet")
        clock.advance(by: 0.002)
        XCTAssertEqual(executor.background.count, 1, "one search for the two keystrokes")

        // A newer query while that search runs: it waits, then wins.
        model.query = "zeta two"
        clock.advance(by: 0.2)
        executor.runAll()
        XCTAssertEqual(model.results.map(\.name), ["Zeta Two"])
        XCTAssertEqual(model.resultsQuery, "zeta two")
        XCTAssertEqual(loader.entriesCalls, 1, "typing never reloads the index")
    }

    func testStaleSearchResultIsNotShown() async {
        let model = await openedModel()
        model.query = "zeta"
        clock.advance(by: 0.2)
        model.query = "beta"  // typed before the first search delivers
        executor.runAll()
        XCTAssertEqual(model.results, [], "the old query's results are dropped")
        clock.advance(by: 0.2)
        executor.runAll()
        XCTAssertEqual(model.results.map(\.name), ["Beta"])
    }

    func testClearingTheQueryClearsResultsAtOnce() async {
        let model = await openedModel()
        model.query = "zeta"
        clock.advance(by: 0.2)
        executor.runAll()
        XCTAssertEqual(model.results.count, 3)
        model.query = "  "
        XCTAssertEqual(model.results, [])
        clock.advance(by: 1)
        XCTAssertTrue(executor.background.isEmpty)
    }

    func testQuerySetBeforeTheIndexLoadsIsSearchedOnLoad() async {
        let model = makeModel()
        model.query = "beta"  // a deep link, before Find has opened
        clock.advance(by: 0.2)
        XCTAssertTrue(executor.background.isEmpty, "no index yet, nothing to search")
        await model.open()?.value
        executor.runAll()
        XCTAssertEqual(model.results.map(\.name), ["Beta"])
    }

    func testEntriesLoadedOncePerOpenAndOnRetryOnly() async {
        let model = makeModel()
        XCTAssertEqual(model.state, .idle)
        XCTAssertEqual(loader.entriesCalls, 0, "nothing is loaded before Find opens")
        await model.open()?.value
        for query in ["z", "ze", "zet", "zeta"] {
            model.query = query
            clock.advance(by: 0.2)
            executor.runAll()
        }
        XCTAssertEqual(loader.entriesCalls, 1)
        await model.open()?.value
        XCTAssertEqual(loader.entriesCalls, 2, "each open asks once")
        await model.retry()?.value
        XCTAssertEqual(loader.entriesCalls, 3)
    }

    func testOpenWhileLoadingSharesTheLoad() async {
        let model = makeModel()
        let first = model.open()
        let second = model.open()
        await first?.value
        await second?.value
        XCTAssertEqual(loader.entriesCalls, 1)
    }

    func testNeedsConnectionAndFailedStates() async {
        loader.state = .needsConnection
        let model = await openedModel()
        XCTAssertEqual(model.state, .needsConnection)
        loader.state = .failed("AutoEq answered with HTTP 500.")
        await model.retry()?.value
        XCTAssertEqual(model.state, .failed("AutoEq answered with HTTP 500."))
        loader.state = .ready(entries)
        await model.retry()?.value
        XCTAssertEqual(model.state, .ready)
    }

    // MARK: - Download and preview

    func testSelectCancelsEarlierDownload() async {
        loader.holdDownloads = true
        let model = await openedModel()
        let first = model.select(entries[0])
        await waitUntilHeld("Zeta One")
        XCTAssertEqual(model.downloading, entries[0])
        let second = model.select(entries[1])
        await waitUntilHeld("Zeta Two")
        XCTAssertEqual(loader.cancelled, ["Zeta One"], "the earlier download is cancelled")
        XCTAssertEqual(model.downloading, entries[1])

        loader.release("Zeta Two")
        await second?.value
        XCTAssertEqual(model.preview?.entry, entries[1])
        XCTAssertNil(model.downloading)

        // The earlier answer arrives late anyway: it must not replace the preview.
        loader.release("Zeta One")
        await first?.value
        XCTAssertEqual(model.preview?.entry, entries[1])
        XCTAssertNil(model.downloadStatus)
    }

    func testCancelDownloadStopsTheSpinner() async {
        loader.holdDownloads = true
        let model = await openedModel()
        let task = model.select(entries[0])
        await waitUntilHeld("Zeta One")
        model.cancelDownload()
        XCTAssertNil(model.downloading)
        XCTAssertEqual(loader.cancelled, ["Zeta One"])
        loader.release("Zeta One")
        await task?.value
        XCTAssertNil(model.preview)
    }

    func testPreviewCarriesAutoEqSourceAndRig() async {
        let model = await openedModel()
        await model.select(entries[0])?.value
        let preview = try? XCTUnwrap(model.preview)
        XCTAssertEqual(preview?.parsed, Self.parsed)
        XCTAssertEqual(preview?.modelName, "Zeta One")
        XCTAssertEqual(preview?.source, "AutoEq · crinacle")
        XCTAssertEqual(preview?.rig, "711")

        await model.select(entries[1])?.value
        XCTAssertEqual(model.preview?.source, "AutoEq · oratory1990")
        XCTAssertNil(model.preview?.rig)
    }

    func testDownloadFailureIsShownInPlace() async {
        let model = await openedModel()
        let cases: [(Error, String)] = [
            (FetchError.network, FindModel.Message.unreachable),
            (FetchError.http(404), FindModel.Message.missing),
            (FetchError.tooLarge, CorrectionImport.message(for: ParseError.tooLarge)),
            (ParseError.noFilters, CorrectionImport.message(for: ParseError.noFilters)),
            (AutoEqError.invalidPath, FindModel.Message.missing),
        ]
        for (error, message) in cases {
            loader.correctionResult = .failure(error)
            await model.select(entries[0])?.value
            XCTAssertNil(model.preview, "\(error)")
            XCTAssertNil(model.downloading)
            XCTAssertEqual(model.downloadStatus?.message, message, "\(error)")
        }
    }

    // MARK: - The setting

    func testSearchDisabledMakesNoRequests() async {
        setting.isEnabled = false
        let model = makeModel()
        XCTAssertFalse(model.searchEnabled)
        XCTAssertNil(model.open())
        model.query = "zeta"
        clock.advance(by: 1)
        XCTAssertNil(model.retry())
        XCTAssertNil(model.select(entries[0]))
        await Task.yield()
        XCTAssertEqual(loader.entriesCalls, 0)
        XCTAssertEqual(loader.downloads, [])
        XCTAssertTrue(executor.background.isEmpty)
        XCTAssertEqual(model.state, .idle)
    }

    func testTurningSearchOffStopsEverythingAndIsSaved() async {
        loader.holdDownloads = true
        let model = await openedModel()
        model.query = "zeta"
        clock.advance(by: 0.2)
        executor.runAll()
        _ = model.select(entries[0])
        await waitUntilHeld("Zeta One")

        model.setSearchEnabled(false)
        XCTAssertFalse(setting.isEnabled)
        XCTAssertFalse(model.searchEnabled)
        XCTAssertEqual(loader.cancelled, ["Zeta One"])
        XCTAssertEqual(model.results, [])
        XCTAssertNil(model.downloading)
        XCTAssertEqual(model.state, .idle)
        loader.release("Zeta One")

        model.setSearchEnabled(true)
        XCTAssertTrue(setting.isEnabled)
        await model.open()?.value
        XCTAssertEqual(loader.entriesCalls, 2)
    }

    // MARK: - Credits

    func testSourcesForCreditsAreUniqueAndSorted() async {
        let model = await openedModel()
        XCTAssertEqual(model.sourcesForCredits, ["Bench", "crinacle", "oratory1990"])
    }

    func testCreditsComeFromTheCacheWithoutARefresh() async {
        let model = makeModel()
        await model.loadCredits()?.value
        XCTAssertEqual(model.sourcesForCredits, ["Bench", "crinacle", "oratory1990"])
        XCTAssertEqual(loader.entriesCalls, 0, "About never asks for a refresh")
        XCTAssertNil(model.loadCredits(), "read once")
        XCTAssertEqual(loader.cachedCalls, 1)
    }
}

final class UserDefaultsSearchSettingTests: XCTestCase {
    func testDefaultsToOnAndPersists() throws {
        let name = "FindModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let setting = UserDefaultsSearchSetting(defaults: defaults)
        XCTAssertTrue(setting.isEnabled)
        setting.isEnabled = false
        XCTAssertEqual(defaults.object(forKey: "autoEqSearchEnabled") as? Bool, false)
        XCTAssertFalse(UserDefaultsSearchSetting(defaults: defaults).isEnabled)
    }
}
