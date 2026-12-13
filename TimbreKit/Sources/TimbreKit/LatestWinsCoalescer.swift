/// Where a `LatestWinsCoalescer` runs its work. Injected so tests run each
/// step by hand instead of on real threads.
public protocol WorkExecutor {
    /// Runs `work` off the main thread (serially with other background work).
    func runInBackground(_ work: @escaping () -> Void)
    /// Runs `work` on the main thread.
    func runOnMain(_ work: @escaping () -> Void)
}

/// Runs an expensive computation off the main thread for a stream of requests
/// (the EQ curve while a point is dragged), keeping only the latest:
///
/// - one computation runs at a time, so work never piles up behind a slow one;
/// - a request made while one runs waits, and a newer request replaces it;
/// - every finished result is delivered, even when a newer request is
///   waiting, so a computation slower than the requests can never freeze
///   what is shown; the latest request runs next, so the last delivery is
///   always the latest request's;
/// - a result older than one already delivered is dropped (it cannot happen
///   with one computation at a time; it guards the ordering).
///
/// Call `submit` on the main thread; `deliver` is called there too. All state
/// is touched only on the main thread, so no lock is needed.
public final class LatestWinsCoalescer<Request, Result> {
    private let executor: WorkExecutor
    private let compute: @Sendable (Request) -> Result
    private let deliver: (Result) -> Void
    private var latest = 0
    private var lastDelivered = 0
    private var isRunning = false
    private var waiting: (request: Request, number: Int)?

    public init(
        executor: WorkExecutor, compute: @escaping @Sendable (Request) -> Result,
        deliver: @escaping (Result) -> Void
    ) {
        self.executor = executor
        self.compute = compute
        self.deliver = deliver
    }

    public func submit(_ request: Request) {
        latest += 1
        if isRunning {
            waiting = (request, latest)
        } else {
            start(request, number: latest)
        }
    }

    private func start(_ request: Request, number: Int) {
        isRunning = true
        let compute = self.compute
        executor.runInBackground { [weak self, executor] in
            let result = compute(request)
            executor.runOnMain { self?.finish(result, number: number) }
        }
    }

    private func finish(_ result: Result, number: Int) {
        isRunning = false
        if number > lastDelivered {
            lastDelivered = number
            deliver(result)
        }
        if let next = waiting {
            waiting = nil
            start(next.request, number: next.number)
        }
    }
}
