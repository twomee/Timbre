import Foundation

/// A device profile as the store resolves it, defaults applied (docs/STORE.md).
/// `enabled` is the output's; the Sound is the active headphones'.
public struct ProfileState: Equatable {
    public var enabled: Bool
    public var soundPresetId: String
    /// The active headphones entry; nil for Default (none, or a stale id).
    public var headphonesId: String?

    public init(enabled: Bool, soundPresetId: String, headphonesId: String? = nil) {
        self.enabled = enabled
        self.soundPresetId = soundPresetId
        self.headphonesId = headphonesId
    }
}

/// One of an output's named headphones. `id` nil is Default: the profile's
/// own Sound and Correction, which is not a stored entry.
public struct HeadphonesInfo: Equatable, Identifiable {
    public static let defaultName = "Default"
    public static let `default` = HeadphonesInfo(id: nil, name: defaultName)

    public var id: String?
    public var name: String

    public init(id: String?, name: String) {
        self.id = id
        self.name = name
    }

    /// Default first, then the stored entries in their order.
    static func list(_ entries: [HeadphonesInfo]) -> [HeadphonesInfo] {
        [.default] + entries.filter { $0.id != nil }
    }
}

/// An output SpringBoard has seen (`seen.<deviceId>`), for the Outputs list.
public struct RememberedOutput: Equatable {
    public var deviceId: String
    public var kind: OutputKind
    public var displayName: String
    public var lastSeen: Date

    public init(deviceId: String, kind: OutputKind, displayName: String, lastSeen: Date) {
        self.deviceId = deviceId
        self.kind = kind
        self.displayName = displayName
        self.lastSeen = lastSeen
    }
}

/// A remembered output with its profile, for the Outputs list and detail.
/// The Sound and Correction are the active headphones'.
public struct RememberedOutputState: Equatable, Identifiable {
    public var output: RememberedOutput
    public var enabled: Bool
    public var soundPresetName: String
    public var correction: Correction?
    /// Default first, then the stored entries.
    public var headphones: [HeadphonesInfo]
    public var activeHeadphonesId: String?

    public var id: String { output.deviceId }

    public init(
        output: RememberedOutput, enabled: Bool, soundPresetName: String, correction: Correction?,
        headphones: [HeadphonesInfo] = [.default], activeHeadphonesId: String? = nil
    ) {
        self.output = output
        self.enabled = enabled
        self.soundPresetName = soundPresetName
        self.correction = correction
        self.headphones = headphones
        self.activeHeadphonesId = activeHeadphonesId
    }
}

/// Which audio units the daemons process (`target`, a `geq_target`).
public enum ProcessingTarget: Int, CaseIterable, Equatable {
    case auto = 0
    case mixer = 1
    case output = 2
    case all = 3

    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .mixer: return "Mixer"
        case .output: return "Output"
        case .all: return "All"
        }
    }
}

/// The global keys of docs/STORE.md, defaults applied and clamped.
public struct GlobalSettings: Equatable {
    public static let preampRange: ClosedRange<Double> = -24...6

    /// The master switch (the app's Settings switch and its Home Screen quick actions).
    public var enabled: Bool
    public var autoPreamp: Bool
    /// dB, used when `autoPreamp` is off.
    public var preamp: Double
    public var target: ProcessingTarget
    public var audiomxd: Bool
    public var mediaserverd: Bool
    public var verbose: Bool
    /// SpringBoard offers a correction (a notification) the first time it sees
    /// an output; the EQ tab's banner follows it too. Read by SpringBoard only.
    public var offerCorrectionForNewDevices: Bool

    public init(
        enabled: Bool = true, autoPreamp: Bool = true, preamp: Double = 0,
        target: ProcessingTarget = .auto, audiomxd: Bool = true, mediaserverd: Bool = true,
        verbose: Bool = false, offerCorrectionForNewDevices: Bool = true
    ) {
        self.enabled = enabled
        self.autoPreamp = autoPreamp
        self.preamp = preamp
        self.target = target
        self.audiomxd = audiomxd
        self.mediaserverd = mediaserverd
        self.verbose = verbose
        self.offerCorrectionForNewDevices = offerCorrectionForNewDevices
    }
}

/// The settings store calls the app makes (TMBStore, docs/STORE.md is the
/// contract). Writers clamp and validate as the store does; read back to see
/// what was kept.
public protocol SettingsStoring: AnyObject {
    // Profiles
    func profile(deviceId: String, kind: OutputKind) -> ProfileState
    func setProfileEnabled(_ enabled: Bool, deviceId: String, kind: OutputKind)
    func setSoundPresetId(_ presetId: String, deviceId: String, kind: OutputKind)

    // Corrections
    func correction(deviceId: String) -> Correction?
    /// Stores (or with nil clears) the correction. False when the store refused
    /// it (its filters decode to nothing); the stored one then stays.
    func setCorrection(_ correction: Correction?, deviceId: String, kind: OutputKind) -> Bool

    // Presets
    func builtinPresets() -> [Preset]
    func userPresets() -> [Preset]
    /// A built-in's or user preset's filters; nil for an unknown id.
    func filters(presetId: String) -> [EQFilter]?
    /// The new preset's id; nil when the name is blank or the filters decode to nothing.
    func addUserPreset(name: String, filters: [EQFilter]) -> String?
    /// Replaces a user preset's filters, or adds it named `nameIfNew`.
    func setUserPresetFilters(_ filters: [EQFilter], presetId: String, nameIfNew: String) -> Bool
    func renameUserPreset(_ presetId: String, to name: String) -> Bool
    /// Profiles that used the preset fall back to Flat.
    func deleteUserPreset(_ presetId: String) -> Bool

    // Headphones (the active one's id is `ProfileState.headphonesId`)
    /// The stored entries in order, without Default.
    func headphones(deviceId: String) -> [HeadphonesInfo]
    /// Adds an entry (Flat, no correction) and makes it active. Its id; nil
    /// for a blank name or an empty device id.
    func addHeadphones(named name: String, deviceId: String, kind: OutputKind) -> String?
    func renameHeadphones(_ id: String, to name: String, deviceId: String) -> Bool
    /// Also deletes its Custom preset; Default becomes active if it was.
    func deleteHeadphones(_ id: String, deviceId: String) -> Bool
    /// nil selects Default. False for an id that names no entry.
    func setActiveHeadphones(_ id: String?, deviceId: String, kind: OutputKind) -> Bool

    // Remembered outputs
    func rememberedOutputs() -> [RememberedOutput]
    func forget(deviceId: String)

    // Globals (the app is their only writer)
    func globals() -> GlobalSettings
    func setMasterEnabled(_ on: Bool)
    func setAutoPreamp(_ on: Bool)
    /// Clamped to -24...+6; a non-finite value is refused.
    func setPreamp(_ db: Double)
    func setTarget(_ target: ProcessingTarget)
    func setAudiomxd(_ on: Bool)
    func setMediaserverd(_ on: Bool)
    func setVerbose(_ on: Bool)
    func setOfferCorrectionForNewDevices(_ on: Bool)
}
