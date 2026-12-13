import Combine
import Foundation

/// The stored correction is already the value the UI shows.
public typealias CorrectionInfo = Correction
/// A built-in or user preset as the Sound picker lists it.
public typealias PresetInfo = Preset

/// The app's state and actions: the profile of the output that is playing,
/// its two filter layers, the preset list and the remembered outputs.
///
/// Every edit is written to the store first and read back (the store clamps),
/// then published through `PublishThrottle`. An edit that would take
/// Correction + Sound past 24 filters is refused with `alert` and writes nothing.
@MainActor
public final class AppModel: ObservableObject {
    public static let customPresetName = "Custom"
    public static let newPointQ = 1.0

    enum Message {
        static let unknownPreset = "That preset no longer exists."
        static let saveFailed = "Couldn't save the change."
        static let presetNameNeeded = "Enter a name for the preset."
        static let presetSaveFailed = "Couldn't save the preset."
        static let renameFailed = "Couldn't rename the preset."
        static let deleteFailed = "Couldn't delete the preset."
        static let correctionUnusable = "The correction has no usable filters."
        static let publishFailed = "Couldn't apply the change. Try \"Check my setup\" in Settings."
    }

    @Published public private(set) var output: OutputInfo
    /// This output's own switch (the profile's `enabled`).
    @Published public private(set) var enabled = false
    @Published public private(set) var correction: CorrectionInfo?
    @Published public private(set) var soundPresetId = ""
    @Published public private(set) var soundFilters: [EQFilter] = []
    @Published public var selectedLayer: Layer = .sound {
        didSet { if oldValue != selectedLayer { selectedFilterIndex = nil } }
    }
    @Published public var selectedFilterIndex: Int?
    /// Built-ins, then user presets in stored order.
    @Published public private(set) var presets: [PresetInfo] = []
    @Published public private(set) var rememberedOutputs: [RememberedOutput] = []
    @Published public var alert: String?

    private let store: SettingsStoring
    private let publisher: Publishing
    private let outputs: OutputProviding
    private let clock: ThrottleClock
    private let scheduler: ThrottleScheduler
    private lazy var throttle = PublishThrottle(clock: clock, scheduler: scheduler) {
        [weak self] in self?.publishNow()
    }

    public init(
        store: SettingsStoring, publisher: Publishing, outputs: OutputProviding,
        clock: ThrottleClock, scheduler: ThrottleScheduler
    ) {
        self.store = store
        self.publisher = publisher
        self.outputs = outputs
        self.clock = clock
        self.scheduler = scheduler
        self.output = outputs.current()
        reload()
        outputs.onChange = { [weak self] in self?.reload() }
    }

    // MARK: - Reading

    /// Re-reads the output and everything shown from the store.
    public func reload() {
        let current = outputs.current()
        if current != output { selectedFilterIndex = nil }
        output = current
        refreshPresets()
        refreshProfile()
        rememberedOutputs = store.rememberedOutputs()
    }

    private func refreshPresets() {
        presets = store.builtinPresets() + store.userPresets()
    }

    private func refreshProfile() {
        let profile = store.profile(deviceId: output.deviceId, kind: output.kind)
        enabled = profile.enabled
        soundPresetId = profile.soundPresetId
        soundFilters = store.filters(presetId: profile.soundPresetId) ?? []
        correction = store.correction(deviceId: output.deviceId)
        if let index = selectedFilterIndex, !filters(of: selectedLayer).indices.contains(index) {
            selectedFilterIndex = nil
        }
    }

    private func filters(of layer: Layer) -> [EQFilter] {
        switch layer {
        case .correction: return correction?.filters ?? []
        case .sound: return soundFilters
        }
    }

    // MARK: - Profile

    public func toggleEnabled() {
        store.setProfileEnabled(!enabled, deviceId: output.deviceId, kind: output.kind)
        refreshProfile()
        throttle.request(.ended)
    }

    public func selectSound(_ id: String) {
        guard let filters = store.filters(presetId: id) else {
            alert = Message.unknownPreset
            return
        }
        if let message = FilterBudget.check(correction: correction?.filters ?? [], sound: filters)
            .message
        {
            alert = message
            return
        }
        store.setSoundPresetId(id, deviceId: output.deviceId, kind: output.kind)
        if selectedLayer == .sound { selectedFilterIndex = nil }
        refreshProfile()
        throttle.request(.ended)
    }

    // MARK: - Presets

    public func saveSoundAs(name: String) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            alert = Message.presetNameNeeded
            return
        }
        guard let id = store.addUserPreset(name: name, filters: soundFilters) else {
            alert = Message.presetSaveFailed
            return
        }
        store.setSoundPresetId(id, deviceId: output.deviceId, kind: output.kind)
        refreshPresets()
        refreshProfile()
        throttle.request(.ended)
    }

    public func renamePreset(_ id: String, to name: String) {
        guard store.renameUserPreset(id, to: name) else {
            alert = Message.renameFailed
            return
        }
        refreshPresets()
        throttle.request(.ended)
    }

    /// Profiles that used the preset fall back to the new-device default.
    public func deletePreset(_ id: String) {
        guard store.deleteUserPreset(id) else {
            alert = Message.deleteFailed
            return
        }
        refreshPresets()
        refreshProfile()
        throttle.request(.ended)
    }

    // MARK: - Points (the selected layer)

    public func addPoint(at freq: Double, gain: Double) {
        let point = EQFilter(
            type: .peak, freq: FilterLimits.clamp(freq, to: FilterLimits.freq),
            gain: FilterLimits.clamp(gain, to: FilterLimits.gain), q: Self.newPointQ)
        let added = edit(.ended) { $0.append(point) }
        if added { selectedFilterIndex = filters(of: selectedLayer).count - 1 }
    }

    public func movePoint(_ index: Int, freq: Double, gain: Double, phase: GesturePhase) {
        editPoint(index, phase: phase) {
            $0.freq = FilterLimits.clamp(freq, to: FilterLimits.freq)
            $0.gain = FilterLimits.clamp(gain, to: FilterLimits.gain)
        }
    }

    public func setQ(_ index: Int, q: Double, phase: GesturePhase) {
        editPoint(index, phase: phase) { $0.q = FilterLimits.clamp(q, to: FilterLimits.q) }
    }

    public func setType(_ index: Int, type: FilterType) {
        editPoint(index, phase: .ended) { $0.type = type }
    }

    public func deletePoint(_ index: Int) {
        guard filters(of: selectedLayer).indices.contains(index) else { return }
        if edit(.ended, { $0.remove(at: index) }) { selectedFilterIndex = nil }
    }

    /// An index that is not a point of the selected layer is ignored.
    private func editPoint(_ index: Int, phase: GesturePhase, _ change: (inout EQFilter) -> Void) {
        guard filters(of: selectedLayer).indices.contains(index) else { return }
        edit(phase) { change(&$0[index]) }
    }

    /// Applies `change` to the selected layer, checks the budget, writes, reads
    /// back and publishes. A change that adds filters past the budget is refused;
    /// one that does not add any (a move, a delete) is allowed even when a
    /// hand-edited store is already over.
    @discardableResult
    private func edit(_ phase: GesturePhase, _ change: (inout [EQFilter]) -> Void) -> Bool {
        let layer = selectedLayer
        var updated = filters(of: layer)
        change(&updated)
        let correctionFilters = layer == .correction ? updated : correction?.filters ?? []
        let sound = layer == .sound ? updated : soundFilters
        let budget = FilterBudget.check(correction: correctionFilters, sound: sound)
        let before = FilterBudget.cost(correction?.filters ?? []) + FilterBudget.cost(soundFilters)
        let after = FilterBudget.cost(correctionFilters) + FilterBudget.cost(sound)
        if let message = budget.message, after > before {
            alert = message
            return false
        }

        let written = layer == .correction ? writeCorrection(updated) : writeSound(updated)
        guard written else {
            alert = Message.saveFailed
            return false
        }
        refreshProfile()
        throttle.request(phase)
        return true
    }

    /// A built-in (or missing) Sound is copied to the device's
    /// `user.custom.<deviceId>` preset, named "Custom", which is then selected,
    /// as the Plan-2 pane did. A user preset is edited in place.
    private func writeSound(_ filters: [EQFilter]) -> Bool {
        let editsInPlace = presets.contains { $0.id == soundPresetId && !$0.isBuiltin }
        let presetId = editsInPlace ? soundPresetId : "user.custom.\(output.deviceId)"
        guard
            store.setUserPresetFilters(
                filters, presetId: presetId, nameIfNew: Self.customPresetName)
        else { return false }
        if presetId != soundPresetId {
            store.setSoundPresetId(presetId, deviceId: output.deviceId, kind: output.kind)
            refreshPresets()
        }
        return true
    }

    /// Edits the stored correction in place (source, model and preamp kept).
    /// Removing its last filter clears it: the store refuses an empty correction.
    private func writeCorrection(_ filters: [EQFilter]) -> Bool {
        guard filters.contains(where: \.enabled) else {
            store.setCorrection(nil, deviceId: output.deviceId, kind: output.kind)
            return true
        }
        var updated = correction ?? Correction(filters: [])
        updated.filters = filters
        store.setCorrection(updated, deviceId: output.deviceId, kind: output.kind)
        return true
    }

    // MARK: - Correction

    public func applyCorrection(_ parsed: ParsedCorrection, source: String, model: String) {
        guard parsed.filters.contains(where: \.enabled) else {
            alert = Message.correctionUnusable
            return
        }
        if let message = FilterBudget.check(correction: parsed.filters, sound: soundFilters).message
        {
            alert = message
            return
        }
        let imported = Correction(
            source: source, model: model, fetchedAt: Date(), preampDb: parsed.preampDb,
            filters: parsed.filters)
        store.setCorrection(imported, deviceId: output.deviceId, kind: output.kind)
        if selectedLayer == .correction { selectedFilterIndex = nil }
        refreshProfile()
        throttle.request(.ended)
    }

    public func clearCorrection() {
        store.setCorrection(nil, deviceId: output.deviceId, kind: output.kind)
        if selectedLayer == .correction { selectedFilterIndex = nil }
        refreshProfile()
        throttle.request(.ended)
    }

    // MARK: - Outputs

    /// Removes the device's profile and hides it until it is seen again.
    public func forget(deviceId: String) {
        store.forget(deviceId: deviceId)
        rememberedOutputs = store.rememberedOutputs()
        refreshProfile()
        throttle.request(.ended)
    }

    // MARK: - Publishing

    /// Publishes the output that is current when the throttle fires, so the
    /// latest stored value and the latest route win. A call route is not
    /// published: a call never switches the playback EQ (as TMBPublisher's
    /// async publish), and SpringBoard publishes when the call ends.
    private func publishNow() {
        let target = output
        guard !target.isCallRoute else { return }
        publisher.publish(for: target) { [weak self] ok in
            if !ok { self?.alert = Message.publishFailed }
        }
    }
}
