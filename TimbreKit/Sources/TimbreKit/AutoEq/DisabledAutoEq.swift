import Foundation

// The owner's kill switch. A build with `AUTOEQ_SEARCH=0` (App/Makefile ->
// -DTIMBRE_NO_AUTOEQ_SEARCH) gives Find these two instead of the live client:
// no AutoEqClient is made, the network adapters are left out of the binary,
// and importing a file or pasted text still works. See CONTRIBUTING.md.

/// "AutoEq search" that is always off and cannot be turned on.
public final class DisabledSearchSetting: AutoEqSearchSetting {
    public init() {}

    public var isEnabled: Bool {
        get { false }
        set {}  // a disabled build has no search to turn on
    }
}

/// An `AutoEqLoading` that never fetches. Unreachable while the setting is
/// off; it exists so a disabled build compiles without the live client.
public struct DisabledAutoEqLoader: AutoEqLoading {
    public static let message = "AutoEq search is not part of this build."

    public init() {}

    public func entries(refreshIfOlderThan maxAge: TimeInterval, ignoringBackOff: Bool) async
        -> AutoEqIndexState
    {
        .failed(Self.message)
    }

    public func cachedEntries() async -> [AutoEqEntry] { [] }

    public func correction(for entry: AutoEqEntry) async throws -> ParsedCorrection {
        throw AutoEqError.disabled
    }
}
