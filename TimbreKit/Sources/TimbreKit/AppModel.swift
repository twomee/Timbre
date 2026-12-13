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
///
/// `alert` is a non-modal status: the EQ screen shows it as a line, never a
/// dialog, so it can never interrupt a gesture. The next successful action
/// clears it (during a live gesture, at its end, so the line doesn't flicker).
@MainActor
public final class AppModel: ObservableObject {
    public static let customPresetName = "Custom"
    public static let newPointQ = 1.0

    enum Message {
        static let unknownPreset = "That preset no longer exists."
        static let saveFailed = "Couldn't save the change."
        static let presetNameNeeded = "Enter a name for the preset."
        static let presetSaveFailed = "Couldn't save the preset."
        static let presetEmpty = "Add a point to the Sound before saving it as a preset."
        static let layerFull = "A layer holds at most 24 filters."
        static let renameFailed = "Couldn't rename the preset."
        static let deleteFailed = "Couldn't delete the preset."
        static let correctionUnusable = "The correction has no usable filters."
        static let publishFailed = "Couldn't apply the change. Try \"Check my setup\" in Settings."
        static let failures: Set<String> = [
            saveFailed, presetSaveFailed, renameFailed, deleteFailed, publishFailed,
        ]
    }

    @Published public private(set) var output: OutputInfo
    /// This output's own switch (the profile's `enabled`).
    @Published public private(set) var enabled = false
    @Published public private(set) var correction: CorrectionInfo?
    @Published public private(set) var soundPresetId = ""
    /// The current Sound's name, looked up by `soundPresetId` among all stored
    /// presets, so it is right even when that preset is not in `presets`
    /// (another device's Custom preset left by an old store).
    @Published public private(set) var soundPresetName = ""
    @Published public private(set) var soundFilters: [EQFilter] = []
    @Published public var selectedLayer: Layer = .sound {
        didSet { if oldValue != selectedLayer { selectedFilterIndex = nil } }
    }
    @Published public var selectedFilterIndex: Int?
    /// Built-ins, then user presets in stored order.
    @Published public private(set) var presets: [PresetInfo] = []
    @Published public private(set) var rememberedOutputs: [RememberedOutput] = []
    /// What went wrong last; nil once an action succeeds or the user dismisses it.
    @Published public var alert: String?

    /// How `alert` is shown: a refusal (the budget, a missing name) or a failure.
    public enum AlertKind: Equatable {
        /// The change was not allowed; nothing is broken.
        case refusal
        /// Saving or applying failed.
        case failure
    }

    public var alertKind: AlertKind? {
        guard let alert else { return nil }
        return Message.failures.contains(alert) ? .failure : .refusal
    }

    private let store: SettingsStoring
    private let publisher: Publishing
    private let outputs: OutputProviding
    private let clock: ThrottleClock
    private let scheduler: ThrottleScheduler
    private var gesture = GestureGate()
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

    /// Re-reads the output and everything shown from the store. Runs on every
    /// route change; the app should also call it when it becomes active, since
    /// a route change while it was suspended may not be delivered.
    ///
    /// When the edited device changes, a live gesture is cancelled and the
    /// selection cleared. When the device or its call state changes, one
    /// publish is requested, so the app's own pending publish can never leave
    /// the new route on the old device's config (it is coalesced, and harmless
    /// if SpringBoard already published).
    public func reload() {
        let current = outputs.current()
        let deviceChanged = current.deviceId != output.deviceId
        let routeChanged = deviceChanged || current.isCallRoute != output.isCallRoute
        if deviceChanged {
            gesture.cancel()
            selectedFilterIndex = nil
        }
        output = current
        refreshPresets()
        refreshProfile()
        rememberedOutputs = store.rememberedOutputs()
        if routeChanged { throttle.request(.ended) }
    }

    /// Built-ins and user presets, without other devices' Custom presets: a
    /// device sees, and can edit, only its own `user.custom.<deviceId>`.
    private func refreshPresets() {
        let ownCustom = customPresetId
        let users = store.userPresets().filter {
            !$0.id.hasPrefix(Self.customPrefix) || $0.id == ownCustom
        }
        presets = store.builtinPresets() + users
    }

    private static let customPrefix = "user.custom."
    private var customPresetId: String { Self.customPrefix + output.deviceId }

    private func refreshProfile() {
        let profile = store.profile(deviceId: output.deviceId, kind: output.kind)
        enabled = profile.enabled
        soundPresetId = profile.soundPresetId
        soundPresetName = presetName(profile.soundPresetId)
        soundFilters = store.filters(presetId: profile.soundPresetId) ?? []
        correction = store.correction(deviceId: output.deviceId)
        if let index = selectedFilterIndex, !filters(of: selectedLayer).indices.contains(index) {
            selectedFilterIndex = nil
        }
    }

    static let missingPresetName = "Missing preset"

    /// A Custom preset that is gone is still "Custom" (it is re-created on the
    /// next edit); any other unknown id plays flat and says so.
    /// Looks in `presets` first (already read), and reads the stored presets
    /// only for one hidden from the list, so a drag frame does no extra reads.
    private func presetName(_ id: String) -> String {
        if let preset = presets.first(where: { $0.id == id }) { return preset.name }
        if let preset = store.userPresets().first(where: { $0.id == id }) { return preset.name }
        return id.hasPrefix(Self.customPrefix) ? Self.customPresetName : Self.missingPresetName
    }

    /// The points shown and edited on the curve.
    public var selectedLayerFilters: [EQFilter] { filters(of: selectedLayer) }

    public var selectedFilter: EQFilter? {
        guard let index = selectedFilterIndex else { return nil }
        let filters = selectedLayerFilters
        return filters.indices.contains(index) ? filters[index] : nil
    }

    /// Filters of both layers that count against the 24.
    public var budgetTotal: Int {
        EQText.budgetTotal(correction: correction?.filters ?? [], sound: soundFilters)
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
        succeeded(.ended)
    }

    public func selectSound(_ id: String) {
        guard let filters = store.filters(presetId: id) else {
            alert = Message.unknownPreset
            return
        }
        if let message = budgetRefusal(correction: correction?.filters ?? [], sound: filters) {
            alert = message
            return
        }
        store.setSoundPresetId(id, deviceId: output.deviceId, kind: output.kind)
        if selectedLayer == .sound { selectedFilterIndex = nil }
        refreshProfile()
        succeeded(.ended)
    }

    // MARK: - Presets

    /// True when the preset was saved; otherwise `alert` says why.
    @discardableResult
    public func saveSoundAs(name: String) -> Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            alert = Message.presetNameNeeded
            return false
        }
        guard !soundFilters.isEmpty else {
            alert = Message.presetEmpty
            return false
        }
        guard let id = store.addUserPreset(name: name, filters: soundFilters) else {
            alert = Message.presetSaveFailed
            return false
        }
        store.setSoundPresetId(id, deviceId: output.deviceId, kind: output.kind)
        refreshPresets()
        refreshProfile()
        succeeded(.ended)
        return true
    }

    public func renamePreset(_ id: String, to name: String) {
        guard store.renameUserPreset(id, to: name) else {
            alert = Message.renameFailed
            return
        }
        refreshPresets()
        refreshProfile()  // the current Sound's name
        succeeded(.ended)
    }

    /// Profiles that used the preset fall back to the new-device default.
    public func deletePreset(_ id: String) {
        guard store.deleteUserPreset(id) else {
            alert = Message.deleteFailed
            return
        }
        refreshPresets()
        refreshProfile()
        succeeded(.ended)
    }

    // MARK: - Points (the selected layer)

    public func addPoint(at freq: Double, gain: Double) {
        let point = EQFilter(
            type: .peak, freq: FilterLimits.clamp(freq, to: FilterLimits.freq),
            gain: FilterLimits.clamp(gain, to: FilterLimits.gain), q: Self.newPointQ)
        let added = edit(.ended) { $0.append(point) }
        if added { selectedFilterIndex = filters(of: selectedLayer).count - 1 }
    }

    /// Part of a gesture: `phase` `.began`, `.changed`, then `.ended`. If the
    /// output changes mid-gesture, the rest of that gesture is ignored.
    public func movePoint(_ index: Int, freq: Double, gain: Double, phase: GesturePhase) {
        editPoint(index, phase: phase) {
            $0.freq = FilterLimits.clamp(freq, to: FilterLimits.freq)
            $0.gain = FilterLimits.clamp(gain, to: FilterLimits.gain)
        }
    }

    /// Part of a gesture, like `movePoint`.
    public func setQ(_ index: Int, q: Double, phase: GesturePhase) {
        editPoint(index, phase: phase) { $0.q = FilterLimits.clamp(q, to: FilterLimits.q) }
    }

    public func setType(_ index: Int, type: FilterType) {
        editPoint(index, phase: .ended, isGesture: false) { $0.type = type }
    }

    public func deletePoint(_ index: Int) {
        guard filters(of: selectedLayer).indices.contains(index) else { return }
        if edit(.ended, { $0.remove(at: index) }) { selectedFilterIndex = nil }
    }

    /// An index that is not a point of the selected layer is ignored, and so
    /// is the rest of a gesture cancelled by an output change.
    private func editPoint(
        _ index: Int, phase: GesturePhase, isGesture: Bool = true,
        _ change: (inout EQFilter) -> Void
    ) {
        if isGesture, !gesture.admit(phase) { return }
        guard filters(of: selectedLayer).indices.contains(index) else { return }
        edit(phase) { change(&$0[index]) }
    }

    /// Applies `change` to the selected layer, checks the budget, writes, reads
    /// back and publishes. Refused (nothing written): a change that takes the
    /// budget past 24 (`budgetRefusal`), or a layer past 24 entries (the store
    /// would cut the list, free 0 dB peaks included).
    @discardableResult
    private func edit(_ phase: GesturePhase, _ change: (inout [EQFilter]) -> Void) -> Bool {
        let layer = selectedLayer
        var updated = filters(of: layer)
        let countBefore = updated.count
        change(&updated)
        let correctionFilters = layer == .correction ? updated : correction?.filters ?? []
        let sound = layer == .sound ? updated : soundFilters
        if updated.count > FilterBudget.limit, updated.count > countBefore {
            alert = Message.layerFull
            return false
        }
        if let message = budgetRefusal(correction: correctionFilters, sound: sound) {
            // Once per gesture, so a refused drag does not re-present the alert.
            if phase == .ended || !gesture.hasAlerted { alert = message }
            gesture.hasAlerted = true
            return false
        }

        let written = layer == .correction ? writeCorrection(updated) : writeSound(updated)
        guard written else {
            alert = Message.saveFailed
            return false
        }
        refreshProfile()
        succeeded(phase)
        return true
    }

    /// A named user preset is shared: it is edited in place, everywhere it is
    /// used ("Save as" makes a copy). Anything else (a built-in, a missing
    /// preset, or another device's Custom preset left by an old store) is
    /// copied to this device's `user.custom.<deviceId>` preset, named "Custom",
    /// which is then selected, as the Plan-2 pane did. `presets` holds only
    /// this device's Custom preset, so another device's is never edited.
    private func writeSound(_ filters: [EQFilter]) -> Bool {
        let editsInPlace = presets.contains { $0.id == soundPresetId && !$0.isBuiltin }
        let presetId = editsInPlace ? soundPresetId : customPresetId
        guard
            store.setUserPresetFilters(
                filters, presetId: presetId, nameIfNew: Self.customPresetName)
        else { return false }
        if presetId != soundPresetId {
            store.setSoundPresetId(presetId, deviceId: output.deviceId, kind: output.kind)
        }
        refreshPresets()  // the picker shows the edited preset's filters
        return true
    }

    /// Edits the stored correction in place (source, model and preamp kept).
    /// Removing its last filter clears it: the store refuses an empty correction.
    private func writeCorrection(_ filters: [EQFilter]) -> Bool {
        guard !filters.isEmpty else {
            return store.setCorrection(nil, deviceId: output.deviceId, kind: output.kind)
        }
        var updated = correction ?? Correction(filters: [])
        updated.filters = filters
        return store.setCorrection(updated, deviceId: output.deviceId, kind: output.kind)
    }

    /// The budget message when Correction + Sound would pass 24 filters and the
    /// change adds cost. One rule for every edit: a change that lowers the
    /// cost (a smaller Sound, a delete) is allowed even on a hand-edited store
    /// that is already over, so the user can always get back under.
    private func budgetRefusal(correction newCorrection: [EQFilter], sound newSound: [EQFilter])
        -> String?
    {
        let before = FilterBudget.cost(correction?.filters ?? []) + FilterBudget.cost(soundFilters)
        let after = FilterBudget.cost(newCorrection) + FilterBudget.cost(newSound)
        guard after > before else { return nil }
        return FilterBudget.check(correction: newCorrection, sound: newSound).message
    }

    // MARK: - Correction

    public func applyCorrection(_ parsed: ParsedCorrection, source: String, model: String) {
        guard parsed.filters.contains(where: \.enabled) else {
            alert = Message.correctionUnusable
            return
        }
        if let message = budgetRefusal(correction: parsed.filters, sound: soundFilters) {
            alert = message
            return
        }
        let imported = Correction(
            source: source, model: model, fetchedAt: Date(), preampDb: parsed.preampDb,
            filters: parsed.filters)
        guard store.setCorrection(imported, deviceId: output.deviceId, kind: output.kind) else {
            alert = Message.correctionUnusable
            return
        }
        if selectedLayer == .correction { selectedFilterIndex = nil }
        refreshProfile()
        succeeded(.ended)
    }

    public func clearCorrection() {
        guard store.setCorrection(nil, deviceId: output.deviceId, kind: output.kind) else {
            alert = Message.saveFailed
            return
        }
        if selectedLayer == .correction { selectedFilterIndex = nil }
        refreshProfile()
        succeeded(.ended)
    }

    // MARK: - Outputs

    /// Removes the device's profile and hides it until it is seen again.
    public func forget(deviceId: String) {
        store.forget(deviceId: deviceId)
        rememberedOutputs = store.rememberedOutputs()
        refreshProfile()
        succeeded(.ended)
    }

    // MARK: - Publishing

    /// After a successful write: clears the status (at a gesture's end, not
    /// mid-gesture, so a repeated publish failure doesn't flicker) and publishes.
    private func succeeded(_ phase: GesturePhase) {
        if phase == .ended { alert = nil }
        throttle.request(phase)
    }

    /// Asks for the current route's profile to be published. The publisher
    /// reads the route and the store when it runs, so the latest stored value
    /// and the route actually playing win. A call route is not published: a
    /// call never switches the playback EQ, and the publish requested when the
    /// call ends (`reload`) applies the edits made during it.
    private func publishNow() {
        guard !output.isCallRoute else { return }
        publisher.publishCurrentOutput { [weak self] ok in
            if !ok { self?.alert = Message.publishFailed }
        }
    }
}
