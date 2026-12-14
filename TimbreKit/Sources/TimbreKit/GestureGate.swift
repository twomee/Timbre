/// Tracks one live gesture (a drag of a point, a Q slider) so it can be
/// cancelled when the output changes under it: the rest of a cancelled
/// gesture is ignored until a new one begins, so nothing it carries is
/// written to the new device.
///
/// A gesture starts with `.began` (or, without one, its first `.changed`) and
/// finishes with `.ended`. `.began` always starts a new gesture, so a gesture
/// whose `.ended` never arrived (a system-cancelled drag) cannot block the next.
struct GestureGate {
    private(set) var isLive = false
    private var cancelled = false
    /// The budget alert was already shown during this gesture.
    var hasAlerted = false

    /// Whether an edit in `phase` may go through.
    mutating func admit(_ phase: GesturePhase) -> Bool {
        switch phase {
        case .began:
            start()
            return true
        case .changed:
            if cancelled { return false }
            if !isLive { start() }
            return true
        case .ended:
            let admitted = !cancelled
            isLive = false
            cancelled = false
            hasAlerted = false
            return admitted
        }
    }

    /// Called when the edited output changes: a live gesture is dropped.
    mutating func cancel() {
        guard isLive else { return }
        isLive = false
        cancelled = true
    }

    private mutating func start() {
        isLive = true
        cancelled = false
        hasAlerted = false
    }
}
