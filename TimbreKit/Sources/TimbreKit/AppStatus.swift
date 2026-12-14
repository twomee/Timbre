/// A message from the model, shown in place on the screen that caused it and
/// never as a dialog. The case says how to show it; the message is the text.
public enum AppStatus: Equatable {
    /// The change was not allowed (the filter budget, a missing name).
    /// Nothing is broken.
    case refusal(String)
    /// Saving or applying failed.
    case failure(String)

    public var message: String {
        switch self {
        case .refusal(let message), .failure(let message): return message
        }
    }

    public var isFailure: Bool {
        if case .failure = self { return true }
        return false
    }
}
