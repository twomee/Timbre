import Foundation

/// A `geq_device_kind` (Shared/geq_device.h), without the C dependency.
public enum OutputKind: Int, Equatable {
    case speaker = 0
    case bluetooth = 1
    case wired = 2
    case usb = 3
    case other = 4

    /// The name shown for an output whose own name is blank (as TMBPaneSupport).
    public var genericName: String {
        switch self {
        case .speaker: return "iPhone Speaker"
        case .bluetooth: return "Bluetooth"
        case .wired: return "Headphones"
        case .usb: return "USB Audio"
        case .other: return "Other"
        }
    }

    /// Whether the output can hold several named headphones. A wired, USB or
    /// other output (an adapter) is one output whatever is plugged into it; a
    /// Bluetooth headset is already its own output, and the speaker is fixed.
    public var holdsHeadphones: Bool {
        switch self {
        case .wired, .usb, .other: return true
        case .speaker, .bluetooth: return false
        }
    }
}

/// The output whose profile the app shows and edits.
public struct OutputInfo: Equatable {
    public var deviceId: String
    public var kind: OutputKind
    public var displayName: String
    /// The route is a call (earpiece or Bluetooth HFP): edits are stored but
    /// not published, and take effect after the call.
    public var isCallRoute: Bool

    public init(deviceId: String, kind: OutputKind, displayName: String, isCallRoute: Bool) {
        self.deviceId = deviceId
        self.kind = kind
        self.displayName = displayName
        self.isCallRoute = isCallRoute
    }

    /// The built-in speaker: what the app edits with no route (TMBPaneSupport outputOrSpeaker:).
    public static let speaker = OutputInfo(
        deviceId: "speaker", kind: .speaker, displayName: "iPhone Speaker", isCallRoute: false)
}

/// Tells the app which output to edit, and when that changes.
public protocol OutputProviding: AnyObject {
    /// The editable output: a call on the earpiece maps to the speaker, no route to the speaker.
    func current() -> OutputInfo
    /// Called on the main queue after the route changed.
    var onChange: (() -> Void)? { get set }
}
