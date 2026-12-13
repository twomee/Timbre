import Foundation

/// A device profile as the store resolves it, defaults applied (docs/STORE.md).
public struct ProfileState: Equatable {
    public var enabled: Bool
    public var soundPresetId: String

    public init(enabled: Bool, soundPresetId: String) {
        self.enabled = enabled
        self.soundPresetId = soundPresetId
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
    /// Profiles that used the preset fall back to the new-device default.
    func deleteUserPreset(_ presetId: String) -> Bool

    // Remembered outputs
    func rememberedOutputs() -> [RememberedOutput]
    func forget(deviceId: String)
}
