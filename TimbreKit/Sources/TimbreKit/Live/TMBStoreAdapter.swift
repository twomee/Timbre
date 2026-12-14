import Foundation

#if canImport(TimbreStoreObjC)
    import TimbreStoreObjC
#endif

/// `SettingsStoring` over the Objective-C TMBStore.
///
/// Thin glue, untested by design: it only converts types. The store's
/// semantics are tested in tests/objc/TMBStoreTests.m and the app's use of
/// them against FakeStore. Call it from the main queue (TMBStore has a single writer).
public final class TMBStoreAdapter: SettingsStoring {
    private let store: TMBStore

    public init(store: TMBStore = TMBStore.shared()) {
        self.store = store
    }

    public func profile(deviceId: String, kind: OutputKind) -> ProfileState {
        let profile = store.profile(forDeviceId: deviceId, kind: kind.deviceKind)
        return ProfileState(
            enabled: profile.enabled, soundPresetId: profile.soundPresetId ?? "builtin.flat",
            headphonesId: profile.headphonesId)
    }

    public func setProfileEnabled(_ enabled: Bool, deviceId: String, kind: OutputKind) {
        store.setProfileEnabled(enabled, forDeviceId: deviceId, kind: kind.deviceKind)
    }

    public func setSoundPresetId(_ presetId: String, deviceId: String, kind: OutputKind) {
        store.setSoundPresetId(presetId, forDeviceId: deviceId, kind: kind.deviceKind)
    }

    public func correction(deviceId: String) -> Correction? {
        store.correctionDict(forDeviceId: deviceId).flatMap {
            Correction(dict: Self.stringKeyed($0))
        }
    }

    /// TMBStore's setter returns nothing, so the result is read back: the
    /// stored filters must be the ones written (the engine keeps enabled ones, at most 24).
    public func setCorrection(_ correction: Correction?, deviceId: String, kind: OutputKind)
        -> Bool
    {
        store.setCorrection(correction?.dict, forDeviceId: deviceId, kind: kind.deviceKind)
        let stored = self.correction(deviceId: deviceId)
        guard let correction else { return stored == nil }
        let expected = correction.filters.filter(\.enabled).prefix(FilterBudget.limit)
        return stored?.filters == Array(expected)
    }

    public func builtinPresets() -> [Preset] {
        store.builtinPresets().compactMap { Preset(dict: Self.stringKeyed($0)) }
    }

    public func userPresets() -> [Preset] {
        store.userPresets().compactMap { Preset(dict: Self.stringKeyed($0)) }
    }

    public func filters(presetId: String) -> [EQFilter]? {
        store.filterDicts(forPresetId: presetId)?.compactMap(Self.filter)
    }

    public func addUserPreset(name: String, filters: [EQFilter]) -> String? {
        store.addUserPresetNamed(name, filters: filters.map(Self.dict))
    }

    public func setUserPresetFilters(_ filters: [EQFilter], presetId: String, nameIfNew: String)
        -> Bool
    {
        store.setUserPresetFilters(
            filters.map(Self.dict), forPresetId: presetId, nameIfNew: nameIfNew)
    }

    public func renameUserPreset(_ presetId: String, to name: String) -> Bool {
        store.renameUserPreset(presetId, to: name)
    }

    public func deleteUserPreset(_ presetId: String) -> Bool {
        store.deleteUserPreset(presetId)
    }

    public func headphones(deviceId: String) -> [HeadphonesInfo] {
        store.headphones(forDeviceId: deviceId).compactMap { entry in
            guard let id = entry["id"] as? String, let name = entry["name"] as? String else {
                return nil
            }
            return HeadphonesInfo(id: id, name: name)
        }
    }

    public func addHeadphones(named name: String, deviceId: String, kind: OutputKind) -> String? {
        store.addHeadphonesNamed(name, forDeviceId: deviceId, kind: kind.deviceKind)
    }

    public func renameHeadphones(_ id: String, to name: String, deviceId: String) -> Bool {
        store.renameHeadphones(id, to: name, forDeviceId: deviceId)
    }

    public func deleteHeadphones(_ id: String, deviceId: String) -> Bool {
        store.deleteHeadphones(id, forDeviceId: deviceId)
    }

    public func setActiveHeadphones(_ id: String?, deviceId: String, kind: OutputKind) -> Bool {
        store.setActiveHeadphones(id, forDeviceId: deviceId, kind: kind.deviceKind)
    }

    public func rememberedOutputs() -> [RememberedOutput] {
        store.seenDevices().compactMap { entry in
            guard let deviceId = entry["deviceId"] as? String,
                let kind = (entry["kind"] as? NSNumber)?.intValue,
                let lastSeen = entry["lastSeen"] as? Date
            else { return nil }
            return RememberedOutput(
                deviceId: deviceId, kind: OutputKind(rawValue: kind) ?? .other,
                displayName: entry["displayName"] as? String ?? "", lastSeen: lastSeen)
        }
    }

    public func forget(deviceId: String) {
        store.forgetDeviceId(deviceId)
    }

    public func globals() -> GlobalSettings {
        let input = store.globalInput()
        return GlobalSettings(
            enabled: input.enabled != 0, autoPreamp: input.auto_preamp != 0,
            preamp: input.manual_preamp_db,
            target: ProcessingTarget(rawValue: Int(input.target.rawValue)) ?? .auto,
            audiomxd: input.process_audiomxd != 0, mediaserverd: input.process_mediaserverd != 0,
            verbose: input.verbose != 0,
            offerCorrectionForNewDevices: store.offerCorrectionForNewDevices())
    }

    public func setMasterEnabled(_ on: Bool) { store.setMasterEnabled(on) }
    public func setAutoPreamp(_ on: Bool) { store.setAutoPreamp(on) }
    public func setPreamp(_ db: Double) { store.setPreamp(db) }
    public func setTarget(_ target: ProcessingTarget) { store.setTarget(target.rawValue) }
    public func setAudiomxd(_ on: Bool) { store.setAudiomxd(on) }
    public func setMediaserverd(_ on: Bool) { store.setMediaserverd(on) }
    public func setVerbose(_ on: Bool) { store.setVerbose(on) }
    public func setOfferCorrectionForNewDevices(_ on: Bool) {
        store.setOfferCorrectionForNewDevices(on)
    }

    private static func filter(_ dict: [AnyHashable: Any]) -> EQFilter? {
        EQFilter(dict: stringKeyed(dict))
    }

    private static func stringKeyed(_ dict: [AnyHashable: Any]) -> [String: Any] {
        dict as? [String: Any] ?? [:]
    }

    private static func dict(_ filter: EQFilter) -> [AnyHashable: Any] { filter.dict }
}
