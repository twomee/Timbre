import Foundation

/// A `geq_device_kind` (Shared/geq_device.h), without the C dependency.
public enum OutputKind: Int, Equatable {
    case speaker = 0
    case bluetooth = 1
    case wired = 2
    case usb = 3
    case other = 4
}

/// The output whose profile the app shows and edits.
public struct OutputInfo: Equatable {
    public var deviceId: String
    public var kind: OutputKind
    public var displayName: String
    /// The route is a call (earpiece or Bluetooth HFP): edits are stored but
    /// not published, and take effect after the call.
    public var isCallRoute: Bool
    /// The route's AVAudioSession port type and UID, so the live publisher can
    /// rebuild the TMBOutput. Empty in tests.
    public var portType: String
    public var uid: String

    public init(
        deviceId: String, kind: OutputKind, displayName: String, isCallRoute: Bool,
        portType: String = "", uid: String = ""
    ) {
        self.deviceId = deviceId
        self.kind = kind
        self.displayName = displayName
        self.isCallRoute = isCallRoute
        self.portType = portType
        self.uid = uid
    }

    /// The built-in speaker: what the app edits with no route (TMBPaneSupport outputOrSpeaker:).
    public static let speaker = OutputInfo(
        deviceId: "speaker", kind: .speaker, displayName: "iPhone Speaker", isCallRoute: false,
        portType: "Speaker")
}

/// Tells the app which output to edit, and when that changes.
public protocol OutputProviding: AnyObject {
    /// The editable output: a call on the earpiece maps to the speaker, no route to the speaker.
    func current() -> OutputInfo
    /// Called on the main queue after the route changed.
    var onChange: (() -> Void)? { get set }
}
