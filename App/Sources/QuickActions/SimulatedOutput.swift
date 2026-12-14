#if DEBUG && targetEnvironment(simulator)
    import Foundation

    /// Simulator-only route override, so the headphones switcher can be checked
    /// on screen (the Simulator only ever has the speaker). Set
    /// `TIMBRE_SIM_OUTPUT=usb:<id>:<name>` (kind is usb, wired or other); the
    /// adapter then reports that output. Compiled out of every device and
    /// release build by the condition above.
    final class SimulatedOutputs: OutputProviding {
        private let wrapped: OutputProviding
        private let override: OutputInfo?

        var onChange: (() -> Void)? {
            get { wrapped.onChange }
            set { wrapped.onChange = newValue }
        }

        init(wrapping wrapped: OutputProviding, environment: [String: String]) {
            self.wrapped = wrapped
            self.override = environment["TIMBRE_SIM_OUTPUT"].flatMap(Self.parse)
        }

        func current() -> OutputInfo { override ?? wrapped.current() }

        /// "usb:<id>:<name>"; the name may contain colons. Nil if malformed.
        static func parse(_ value: String) -> OutputInfo? {
            let parts = value.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, !parts[1].isEmpty else { return nil }
            let kind: OutputKind
            switch parts[0] {
            case "usb": kind = .usb
            case "wired": kind = .wired
            case "other": kind = .other
            default: return nil
            }
            let id = "\(parts[0])/\(parts[1])"
            return OutputInfo(
                deviceId: id, kind: kind, displayName: String(parts[2]), isCallRoute: false)
        }
    }
#endif
