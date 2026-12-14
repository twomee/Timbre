import Foundation

/// The app-local "AutoEq search" switch. The live one is
/// `UserDefaultsSearchSetting`; tests use a plain object.
public protocol AutoEqSearchSetting: AnyObject {
    var isEnabled: Bool { get set }
}

/// A downloaded AutoEq correction, ready for `ImportPreview`: the fields come
/// filled in, with the source credited as "AutoEq · <source>".
public struct AutoEqPreview: Equatable {
    public let entry: AutoEqEntry
    public let parsed: ParsedCorrection

    public var modelName: String { entry.name }
    public var source: String { FindModel.credit(for: entry) }
    public var rig: String? { entry.rig }
}

/// AutoEq search in the Find tab.
///
/// How it talks to the network (Review Focus 2 and 3):
/// - the index is asked for once per Find open (`open`) or when the user taps
///   "Try again" (`retry`), never on a keystroke; typing only filters the
///   entries already loaded;
/// - a keystroke is searched after 150 ms of quiet, off the main thread, and
///   only the latest query's results are shown;
/// - `select` downloads one correction, cancelling any earlier download; a
///   late answer to an earlier one is dropped;
/// - with the setting off, nothing is asked for at all.
@MainActor
public final class FindModel: ObservableObject {
    public enum State: Equatable {
        /// Not opened yet, or search is off.
        case idle
        case loading
        case ready
        /// No index on the device and no network.
        case needsConnection
        case failed(String)
    }

    /// Words shown for a download that failed.
    public enum Message {
        public static let unreachable =
            "AutoEq could not be reached. Check the connection and try again."
        public static let missing = "AutoEq has no ParametricEQ file for this model."
        public static let failed = "The correction could not be downloaded."
    }

    public static let debounce: TimeInterval = 0.15

    /// "AutoEq · crinacle": the source stored with an applied correction.
    public nonisolated static func credit(for entry: AutoEqEntry) -> String {
        "AutoEq · \(entry.source)"
    }

    /// "crinacle · 711", or just the source: a result row's second line.
    public nonisolated static func detail(for entry: AutoEqEntry) -> String {
        entry.rig.map { "\(entry.source) · \($0)" } ?? entry.source
    }

    @Published public var query = "" {
        didSet { if query != oldValue { queryChanged() } }
    }
    @Published public private(set) var results: [AutoEqEntry] = []
    /// The query `results` answer (they can lag the field by one search).
    @Published public private(set) var resultsQuery = ""
    @Published public private(set) var state: State = .idle
    @Published public private(set) var searchEnabled: Bool
    @Published public private(set) var preview: AutoEqPreview?
    /// The entry being downloaded, for its row's spinner.
    @Published public private(set) var downloading: AutoEqEntry?
    @Published public private(set) var downloadStatus: AppStatus?
    /// Every source in the loaded index, sorted, for About.
    @Published public private(set) var sourcesForCredits: [String] = []

    private let loader: AutoEqLoading
    private let setting: AutoEqSearchSetting
    private let scheduler: ThrottleScheduler
    private var searcher: LatestWinsCoalescer<SearchRequest, SearchResult>!
    private var index: AutoEqSearchIndex?
    private var pendingSearch: ScheduledWork?
    private var load: Task<Void, Never>?
    private var loadGeneration = 0
    private var download: Task<Void, Never>?
    private var downloadGeneration = 0
    private var creditsRead = false

    private struct SearchRequest {
        let index: AutoEqSearchIndex
        let query: String
    }

    private struct SearchResult {
        let query: String
        let entries: [AutoEqEntry]
    }

    public init(
        loader: AutoEqLoading, setting: AutoEqSearchSetting, executor: WorkExecutor,
        scheduler: ThrottleScheduler
    ) {
        self.loader = loader
        self.setting = setting
        self.scheduler = scheduler
        searchEnabled = setting.isEnabled
        searcher = LatestWinsCoalescer(
            executor: executor,
            compute: { SearchResult(query: $0.query, entries: $0.index.search($0.query)) },
            deliver: { [weak self] in self?.deliver($0) })
    }

    // MARK: - The index

    /// Find was opened: ask for the index once. Returns the load (nil when
    /// search is off), which a second call while it runs shares.
    @discardableResult
    public func open() -> Task<Void, Never>? {
        guard searchEnabled else { return nil }
        if let load { return load }
        if state != .ready { state = .loading }
        loadGeneration += 1
        let generation = loadGeneration
        let task = Task { [loader] in
            let answer = await loader.entries(refreshIfOlderThan: AutoEqClient.refreshInterval)
            // Keys are folded off the main thread: about 9,000 names.
            var built: AutoEqSearchIndex?
            if case .ready(let entries) = answer {
                built = await Task.detached(priority: .userInitiated) {
                    AutoEqSearchIndex(entries)
                }.value
            }
            self.loaded(answer, index: built, generation: generation)
        }
        load = task
        return task
    }

    /// "Try again" after a failure: the same as opening Find again.
    @discardableResult
    public func retry() -> Task<Void, Never>? { open() }

    private func loaded(
        _ answer: AutoEqIndexState, index built: AutoEqSearchIndex?, generation: Int
    ) {
        guard generation == loadGeneration, searchEnabled else { return }
        load = nil
        switch answer {
        case .ready(let entries):
            index = built
            sourcesForCredits = Self.sources(of: entries)
            creditsRead = true
            state = .ready
            searchNow()
        case .needsConnection:
            // A failed refresh with an index already loaded keeps it usable.
            if index == nil { state = .needsConnection }
        case .failed(let message):
            if index == nil { state = .failed(message) }
        }
    }

    /// Reads the sources of the index already on the device, for About,
    /// without any request. Once per launch; nil when already read.
    @discardableResult
    public func loadCredits() -> Task<Void, Never>? {
        guard !creditsRead else { return nil }
        creditsRead = true
        return Task { [loader] in
            let entries = await loader.cachedEntries()
            if self.sourcesForCredits.isEmpty { self.sourcesForCredits = Self.sources(of: entries) }
        }
    }

    private static func sources(of entries: [AutoEqEntry]) -> [String] {
        Set(entries.map(\.source)).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    // MARK: - Search

    private func queryChanged() {
        pendingSearch?.cancel()
        pendingSearch = nil
        guard !Self.isBlank(query) else {
            results = []
            resultsQuery = query
            return
        }
        pendingSearch = scheduler.schedule(after: Self.debounce) { [weak self] in
            self?.pendingSearch = nil
            self?.searchNow()
        }
    }

    private func searchNow() {
        guard searchEnabled, let index, !Self.isBlank(query) else { return }
        searcher.submit(SearchRequest(index: index, query: query))
    }

    private func deliver(_ result: SearchResult) {
        // Only the field's current text: a search for an older query, or one
        // that finished after search was turned off, is dropped.
        guard searchEnabled, result.query == query else { return }
        results = result.entries
        resultsQuery = result.query
    }

    private static func isBlank(_ text: String) -> Bool {
        text.allSatisfy { $0.isWhitespace }
    }

    // MARK: - Download

    /// Downloads `entry`'s correction for the preview, cancelling any earlier
    /// download. Returns the download (nil when search is off).
    @discardableResult
    public func select(_ entry: AutoEqEntry) -> Task<Void, Never>? {
        guard searchEnabled else { return nil }
        cancelDownload()
        preview = nil
        downloadStatus = nil
        downloading = entry
        let generation = downloadGeneration
        let task = Task { [loader] in
            let result: Result<ParsedCorrection, Error>
            do {
                result = .success(try await loader.correction(for: entry))
            } catch {
                result = .failure(error)
            }
            self.downloaded(result, entry: entry, generation: generation)
        }
        download = task
        return task
    }

    /// Stops the download in flight, if any; its answer is dropped.
    public func cancelDownload() {
        download?.cancel()
        download = nil
        downloadGeneration += 1
        downloading = nil
    }

    /// The preview was applied or replaced by an import.
    public func clearPreview() {
        preview = nil
        downloadStatus = nil
    }

    private func downloaded(
        _ result: Result<ParsedCorrection, Error>, entry: AutoEqEntry, generation: Int
    ) {
        guard generation == downloadGeneration else { return }
        download = nil
        downloading = nil
        switch result {
        case .success(let parsed):
            preview = AutoEqPreview(entry: entry, parsed: parsed)
        case .failure(let error):
            downloadStatus = .failure(Self.message(for: error))
        }
    }

    static func message(for error: Error) -> String {
        switch error {
        case let error as ParseError: return CorrectionImport.message(for: error)
        case FetchError.tooLarge: return CorrectionImport.message(for: ParseError.tooLarge)
        case FetchError.network: return Message.unreachable
        case FetchError.http(404), AutoEqError.invalidPath: return Message.missing
        default: return Message.failed
        }
    }

    // MARK: - The setting

    /// The "AutoEq search" switch. Off stops any load, search and download
    /// and forgets the index, so nothing more is fetched.
    public func setSearchEnabled(_ on: Bool) {
        setting.isEnabled = on
        guard on != searchEnabled else { return }
        searchEnabled = on
        guard !on else { return }
        load?.cancel()
        load = nil
        loadGeneration += 1
        cancelDownload()
        pendingSearch?.cancel()
        pendingSearch = nil
        index = nil
        results = []
        resultsQuery = ""
        preview = nil
        downloadStatus = nil
        state = .idle
    }
}
