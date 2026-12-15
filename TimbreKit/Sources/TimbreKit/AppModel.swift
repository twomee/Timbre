import Combine
import Foundation

/// The stored correction is already the value the UI shows.
public typealias CorrectionInfo = Correction
/// A built-in or user preset as the Sound picker lists it.
public typealias PresetInfo = Preset

/// The app's state and actions: the profile of the output that is playing,
/// its headphones, its two filter layers, the preset list and the remembered
/// outputs.
///
/// The Sound and Correction shown are the active headphones' (Default is the
/// profile's own). Changing the active headphones is treated like an output
/// change: a live gesture is cancelled and the selection cleared.
///
/// Every edit is written to the store and read back (the store clamps), then
/// published through `PublishThrottle`. During a live gesture the edit is
/// kept in memory and written only right before the throttle publishes, and
/// at the release: a 120 Hz drag costs about 30 store writes a second, not
/// one per touch event. An edit that would take Correction + Sound past 24
/// filters is refused with `status` and writes nothing; one that changes
/// nothing writes and publishes nothing.
///
/// `status` is non-modal: every screen shows it as a line, never a dialog,
/// so it can never interrupt a gesture. The next successful action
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
        static let headphonesNameNeeded = "Enter a name for the headphones."
        static let headphonesFailed = "Couldn't save the headphones."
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
    /// This output's headphones: Default first, then the stored entries.
    @Published public private(set) var headphones: [HeadphonesInfo] = [.default]
    /// The headphones whose Sound and Correction are shown; nil is Default.
    @Published public private(set) var activeHeadphonesId: String?
    @Published public var selectedLayer: Layer = .sound {
        didSet { if oldValue != selectedLayer { selectedFilterIndex = nil } }
    }
    @Published public var selectedFilterIndex: Int?
    /// A counter, not a flag: each increment is one "open Find" request from
    /// the EQ screen. The root view reacts to the change and switches tabs; a
    /// counter needs no reset, so a repeated request is never missed.
    @Published public private(set) var openFindRequests = 0
    /// The query the latest "open Find" request carries ("" for none), until
    /// the root view takes it. Kept apart from the counter so a request made
    /// before any view exists (a notification tap on a cold launch) waits.
    private var pendingFind: String?
    /// Built-ins, then user presets in stored order.
    @Published public private(set) var presets: [PresetInfo] = []
    @Published public private(set) var rememberedOutputs: [RememberedOutput] = []
    /// The remembered outputs other than the one playing, with their profiles.
    @Published public private(set) var remembered: [RememberedOutputState] = []
    /// The global keys (Settings).
    @Published public private(set) var globals = GlobalSettings()
    /// What went wrong last; nil once an action succeeds or the user dismisses it.
    @Published public var status: AppStatus?

    private let store: SettingsStoring
    private let publisher: Publishing
    private let outputs: OutputProviding
    private let clock: ThrottleClock
    private let scheduler: ThrottleScheduler
    private var gesture = GestureGate()
    /// Layers edited in memory by a live gesture and not yet written.
    private var unwrittenLayers: Set<Layer> = []
    private lazy var throttle = PublishThrottle(clock: clock, scheduler: scheduler) {
        [weak self] in
        self?.writeUnwritten()
        self?.publishNow()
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
        writeUnwritten()  // to the device it was made on, before the output moves
        let current = outputs.current()
        let deviceChanged = current.deviceId != output.deviceId
        let routeChanged = deviceChanged || current.isCallRoute != output.isCallRoute
        if deviceChanged {
            gesture.cancel()
            selectedFilterIndex = nil
            selectedLayer = .sound
        }
        output = current
        refreshPresets()
        refreshProfile()
        refreshHeadphones()
        globals = store.globals()
        refreshRemembered()
        if routeChanged { throttle.request(.ended) }
    }

    /// Built-ins and user presets, without the other Custom presets: the
    /// active headphones see, and can edit, only their own Custom
    /// (`user.custom.<deviceId>` for Default, `.../<hpId>` for an entry), not
    /// another device's or the output's other headphones'.
    private func refreshPresets() {
        let ownCustom = customPresetId
        let users = store.userPresets().filter {
            !$0.id.hasPrefix(Self.customPrefix) || $0.id == ownCustom
        }
        presets = store.builtinPresets() + users
    }

    /// Recognises every Custom preset, a headphones entry's
    /// (`user.custom.<deviceId>/<hpId>`) included. Used only to hide Customs;
    /// the id itself is never parsed.
    private static let customPrefix = "user.custom."
    /// The active headphones' own Custom preset.
    private var customPresetId: String {
        CustomPresetId.make(deviceId: output.deviceId, headphonesId: activeHeadphonesId)
    }

    /// The Sound's filters come from `presets` when it is listed (already
    /// decoded by `refreshPresets`, which runs after every preset write), so a
    /// stored change decodes `presets.user` once, not twice.
    ///
    /// When the active headphones changed, a live gesture is cancelled (as on
    /// an output change, so nothing of it lands on the new headphones), the
    /// selection is cleared and the preset list follows their own Custom.
    private func refreshProfile() {
        let profile = store.profile(deviceId: output.deviceId, kind: output.kind)
        if profile.headphonesId != activeHeadphonesId {
            activeHeadphonesId = profile.headphonesId
            gesture.cancel()
            selectedFilterIndex = nil
            selectedLayer = .sound
            refreshPresets()
        }
        enabled = profile.enabled
        soundPresetId = profile.soundPresetId
        soundPresetName = presetName(profile.soundPresetId)
        soundFilters =
            presets.first { $0.id == profile.soundPresetId }?.filters
            ?? store.filters(presetId: profile.soundPresetId) ?? []
        correction = store.correction(deviceId: output.deviceId)
        // Without a correction there is no layer to edit but Sound.
        if correction == nil { selectedLayer = .sound }
        if let index = selectedFilterIndex, !filters(of: selectedLayer).indices.contains(index) {
            selectedFilterIndex = nil
        }
    }

    /// The Sound's name by TMBStore's rule (`SoundNaming`). Looks in `presets` first (already read), and reads the
    /// stored presets only for one hidden from the list.
    private func presetName(_ id: String) -> String {
        let stored =
            presets.first { $0.id == id }?.name
            ?? store.userPresets().first { $0.id == id }?.name
        return SoundNaming.name(presetId: id, storedName: stored)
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
        writeUnwritten()
        store.setProfileEnabled(!enabled, deviceId: output.deviceId, kind: output.kind)
        refreshProfile()
        succeeded(.ended)
    }

    public func selectSound(_ id: String) {
        writeUnwritten()
        guard let filters = store.filters(presetId: id) else {
            status = .refusal(Message.unknownPreset)
            return
        }
        if let message = budgetRefusal(correction: correction?.filters ?? [], sound: filters) {
            status = .refusal(message)
            return
        }
        store.setSoundPresetId(id, deviceId: output.deviceId, kind: output.kind)
        if selectedLayer == .sound { selectedFilterIndex = nil }
        refreshProfile()
        succeeded(.ended)
    }

    // MARK: - Presets

    /// True when the preset was saved; otherwise `status` says why.
    @discardableResult
    public func saveSoundAs(name: String) -> Bool {
        writeUnwritten()
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = .refusal(Message.presetNameNeeded)
            return false
        }
        guard !soundFilters.isEmpty else {
            status = .refusal(Message.presetEmpty)
            return false
        }
        let name = TextLimits.clipped(name, to: TextLimits.presetName)
        guard let id = store.addUserPreset(name: name, filters: soundFilters) else {
            status = .failure(Message.presetSaveFailed)
            return false
        }
        store.setSoundPresetId(id, deviceId: output.deviceId, kind: output.kind)
        refreshPresets()
        refreshProfile()
        succeeded(.ended)
        return true
    }

    /// True when the preset was renamed; otherwise `status` says why. The
    /// name is trimmed by the store and cut to `TextLimits.presetName`.
    @discardableResult
    public func renamePreset(_ id: String, to name: String) -> Bool {
        writeUnwritten()
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = .refusal(Message.presetNameNeeded)
            return false
        }
        let name = TextLimits.clipped(name, to: TextLimits.presetName)
        guard store.renameUserPreset(id, to: name) else {
            status = .failure(Message.renameFailed)
            return false
        }
        refreshPresets()
        refreshProfile()  // the current Sound's name
        refreshRemembered()
        succeeded(.ended)
        return true
    }

    /// True when the preset was deleted; otherwise `status` says why.
    /// Profiles and headphones that used the preset fall back to Flat.
    @discardableResult
    public func deletePreset(_ id: String) -> Bool {
        writeUnwritten()
        guard store.deleteUserPreset(id) else {
            status = .failure(Message.deleteFailed)
            return false
        }
        refreshPresets()
        refreshProfile()
        globals = store.globals()  // re-read the globals: the store may have changed them
        refreshRemembered()
        succeeded(.ended)
        return true
    }

    // MARK: - Headphones

    /// Shown for wired, USB and other outputs only (`OutputKind.holdsHeadphones`).
    public var showsHeadphonesSwitcher: Bool { output.kind.holdsHeadphones }

    public var activeHeadphonesName: String {
        headphones.first { $0.id == activeHeadphonesId }?.name ?? HeadphonesInfo.defaultName
    }

    /// What an edit or an imported correction applies to: the output, and the
    /// headphones unless they are Default ("USB-C Adapter · KZ ZSN").
    public var targetName: String {
        guard activeHeadphonesId != nil else { return output.displayName }
        return "\(output.displayName) · \(activeHeadphonesName)"
    }

    /// Find's apply button.
    public var applyCorrectionTitle: String { "Apply to \(targetName)" }

    /// Makes `id` (nil for Default) the headphones whose layers play and are
    /// edited: saved, then published. A live gesture is cancelled. A failure
    /// goes to the status line and nothing changes.
    public func selectHeadphones(_ id: String?) {
        writeUnwritten()  // to the headphones it was made on, before they change
        guard id != activeHeadphonesId else { return }
        guard store.setActiveHeadphones(id, deviceId: output.deviceId, kind: output.kind) else {
            status = .failure(Message.headphonesFailed)
            refreshHeadphones()  // the list may be stale
            return
        }
        headphonesChanged()
    }

    /// Adds headphones to this output; they start Flat with no correction and
    /// become active. True when added; otherwise `status` says why. The name
    /// is trimmed by the store and cut to `TextLimits.presetName`.
    @discardableResult
    public func addHeadphones(named name: String) -> Bool {
        writeUnwritten()
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = .refusal(Message.headphonesNameNeeded)
            return false
        }
        let name = TextLimits.clipped(name, to: TextLimits.presetName)
        guard store.addHeadphones(named: name, deviceId: output.deviceId, kind: output.kind) != nil
        else {
            status = .failure(Message.headphonesFailed)
            return false
        }
        headphonesChanged()
        return true
    }

    /// Renames a stored entry (Default has no stored name). True when renamed.
    @discardableResult
    public func renameHeadphones(_ id: String, to name: String) -> Bool {
        writeUnwritten()
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = .refusal(Message.headphonesNameNeeded)
            return false
        }
        let name = TextLimits.clipped(name, to: TextLimits.presetName)
        guard store.renameHeadphones(id, to: name, deviceId: output.deviceId) else {
            status = .failure(Message.headphonesFailed)
            return false
        }
        headphonesChanged()
        return true
    }

    /// Deletes a stored entry and its Custom preset (Default cannot be
    /// deleted). Deleting the active one makes Default active. True when deleted.
    @discardableResult
    public func deleteHeadphones(_ id: String) -> Bool {
        writeUnwritten()
        guard store.deleteHeadphones(id, deviceId: output.deviceId) else {
            status = .failure(Message.headphonesFailed)
            return false
        }
        headphonesChanged()
        return true
    }

    /// After a stored headphones change: re-read (`refreshProfile` cancels a
    /// live gesture if the active headphones changed) and publish.
    private func headphonesChanged() {
        refreshProfile()
        refreshHeadphones()
        succeeded(.ended)
    }

    private func refreshHeadphones() {
        headphones = HeadphonesInfo.list(store.headphones(deviceId: output.deviceId))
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
        let current = filters(of: layer)
        var updated = current
        let countBefore = updated.count
        change(&updated)
        guard updated != current else {
            // Nothing to write (a gesture's start, a pinch back to where it
            // began). A release still stores what its gesture left in memory.
            return phase == .ended && !unwrittenLayers.isEmpty ? commitUnwritten() : true
        }
        let correctionFilters = layer == .correction ? updated : correction?.filters ?? []
        let sound = layer == .sound ? updated : soundFilters
        if updated.count > FilterBudget.limit, updated.count > countBefore {
            status = .refusal(Message.layerFull)
            return false
        }
        if let message = budgetRefusal(correction: correctionFilters, sound: sound) {
            // Once per gesture, so a refused drag does not re-present the alert.
            if phase == .ended || !gesture.hasAlerted { status = .refusal(message) }
            gesture.hasAlerted = true
            return false
        }

        setInMemory(updated, layer: layer)
        unwrittenLayers.insert(layer)
        guard phase == .ended else {
            throttle.request(phase)  // writes the layer right before it publishes
            return true
        }
        return commitUnwritten()
    }

    private func setInMemory(_ filters: [EQFilter], layer: Layer) {
        switch layer {
        case .sound:
            soundFilters = filters
        case .correction:
            if filters.isEmpty {
                correction = nil
            } else {
                var updated = correction ?? Correction(filters: [])
                updated.filters = filters
                correction = updated
            }
        }
    }

    /// Writes now and publishes at once: the end of an edit.
    private func commitUnwritten() -> Bool {
        guard writeUnwritten() else { return false }
        succeeded(.ended)
        return true
    }

    /// Writes the layers a gesture changed in memory, then reads the profile
    /// back. False (with `status`) when the store refused; the model then shows
    /// what is stored. Runs before every publish and every other action, so the
    /// store is never behind what a publish or another write reads.
    @discardableResult
    private func writeUnwritten() -> Bool {
        guard !unwrittenLayers.isEmpty else { return true }
        let layers = unwrittenLayers
        unwrittenLayers = []
        var written = true
        if layers.contains(.correction) {
            written = writeCorrection(correction?.filters ?? []) && written
        }
        if layers.contains(.sound) { written = writeSound(soundFilters) && written }
        if !written { status = .failure(Message.saveFailed) }
        refreshProfile()
        return written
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

    /// What `applyCorrection` decided, synchronously. `.saved` means the
    /// correction is stored and a publish was requested; it says nothing about
    /// that publish, whose failure arrives later through `status`.
    public enum ApplyOutcome: Equatable {
        case saved
        case refused(String)
    }

    @discardableResult
    public func applyCorrection(
        _ parsed: ParsedCorrection, source: String, model: String, rig: String? = nil
    ) -> ApplyOutcome {
        writeUnwritten()
        guard parsed.filters.contains(where: \.enabled) else {
            return refuseCorrection(Message.correctionUnusable)
        }
        if let message = budgetRefusal(correction: parsed.filters, sound: soundFilters) {
            return refuseCorrection(message)
        }
        let imported = Correction(
            source: source, model: model, rig: rig, fetchedAt: Date(),
            preampDb: parsed.preampDb,
            filters: parsed.filters)
        guard store.setCorrection(imported, deviceId: output.deviceId, kind: output.kind) else {
            return refuseCorrection(Message.correctionUnusable)
        }
        if selectedLayer == .correction { selectedFilterIndex = nil }
        refreshProfile()
        succeeded(.ended)
        return .saved
    }

    private func refuseCorrection(_ message: String) -> ApplyOutcome {
        status = .refusal(message)
        return .refused(message)
    }

    /// Removes the correction of the output playing (`deviceId` nil) or of a
    /// remembered output. True when it was removed; false, with nothing
    /// written, for an id that is neither; false with `status` when the store
    /// refused.
    @discardableResult
    public func clearCorrection(deviceId: String? = nil) -> Bool {
        writeUnwritten()
        let target = deviceId ?? output.deviceId
        let kind: OutputKind
        if target == output.deviceId {
            kind = output.kind
        } else if let device = rememberedOutputs.first(where: { $0.deviceId == target }) {
            kind = device.kind
        } else {
            return false
        }
        guard store.setCorrection(nil, deviceId: target, kind: kind) else {
            status = .failure(Message.saveFailed)
            return false
        }
        if target == output.deviceId {
            if selectedLayer == .correction { selectedFilterIndex = nil }
            refreshProfile()
        }
        refreshRemembered()
        succeeded(.ended)
        return true
    }

    // MARK: - Outputs

    /// Removes the device's profile and hides it until it is seen again.
    public func forget(deviceId: String) {
        writeUnwritten()
        store.forget(deviceId: deviceId)
        refreshRemembered()
        refreshProfile()
        refreshHeadphones()
        succeeded(.ended)
    }

    /// A remembered output's own switch. An id that is not remembered is ignored.
    public func setRememberedEnabled(_ enabled: Bool, deviceId: String) {
        writeUnwritten()
        guard let device = rememberedOutputs.first(where: { $0.deviceId == deviceId }) else {
            return
        }
        store.setProfileEnabled(enabled, deviceId: deviceId, kind: device.kind)
        refreshRemembered()
        if deviceId == output.deviceId { refreshProfile() }
        succeeded(.ended)
    }

    private func refreshRemembered() {
        rememberedOutputs = store.rememberedOutputs()
        remembered = rememberedOutputs.filter { $0.deviceId != output.deviceId }.map {
            var device = $0
            if device.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                device.displayName = device.kind.genericName
            }
            let profile = store.profile(deviceId: device.deviceId, kind: device.kind)
            return RememberedOutputState(
                output: device, enabled: profile.enabled,
                soundPresetName: presetName(profile.soundPresetId),
                correction: store.correction(deviceId: device.deviceId),
                headphones: HeadphonesInfo.list(store.headphones(deviceId: device.deviceId)),
                activeHeadphonesId: profile.headphonesId)
        }
    }

    // MARK: - Globals (Settings)

    public enum Daemon: Equatable {
        case audiomxd
        case mediaserverd
    }

    /// The master switch: saved, then published through the coalescing
    /// publisher. A write the store did not keep goes to the status line (the
    /// switch then shows what is stored), and so does a failed publish.
    public func setMasterEnabled(_ on: Bool) {
        writeUnwritten()
        store.setMasterEnabled(on)
        globals = store.globals()
        guard globals.enabled == on else {
            status = .failure(Message.saveFailed)  // nothing changed: nothing to publish
            return
        }
        succeeded(.ended)
    }

    /// A Home Screen quick action. It always writes and publishes, even when
    /// the switch already matches: it is the safety net, so it re-sends the
    /// stored state in case an earlier publish failed.
    public func perform(_ action: QuickAction) {
        setMasterEnabled(action.enables)
    }

    public func setAutoPreamp(_ on: Bool) {
        writeGlobal(.ended) { $0.setAutoPreamp(on) }
    }

    /// The manual preamp, from a slider: `.changed` while it is dragged, then
    /// `.ended`. Rounded to 0.1 dB and clamped to -24...+6; a non-number is ignored.
    public func setPreamp(_ db: Double, phase: GesturePhase) {
        guard db.isFinite else { return }
        let range = GlobalSettings.preampRange
        let stepped = min(max((db * 10).rounded() / 10, range.lowerBound), range.upperBound)
        writeGlobal(phase) { $0.setPreamp(stepped) }
    }

    public func setTarget(_ target: ProcessingTarget) {
        writeGlobal(.ended) { $0.setTarget(target) }
    }

    public func setDaemon(_ daemon: Daemon, on: Bool) {
        writeGlobal(.ended) { store in
            switch daemon {
            case .audiomxd: store.setAudiomxd(on)
            case .mediaserverd: store.setMediaserverd(on)
            }
        }
    }

    public func setVerbose(_ on: Bool) {
        writeGlobal(.ended) { $0.setVerbose(on) }
    }

    /// "Offer a correction for new headphones". Stored, never published: only
    /// SpringBoard reads it, from the store, when it sees a new device. A write
    /// the store did not keep goes to the status line.
    public func setOfferCorrectionForNewDevices(_ on: Bool) {
        store.setOfferCorrectionForNewDevices(on)
        globals = store.globals()
        status = globals.offerCorrectionForNewDevices == on ? nil : .failure(Message.saveFailed)
    }

    /// What the empty CORRECTION row searches Find for. Only a name that is
    /// the headphones' own: the active named headphones (not Default), else a
    /// Bluetooth device's name. A USB, wired or other output's name is the
    /// adapter's or the port's ("USB-C to 3.5mm", "Headphones", a TV), so
    /// those, and the speaker, open Find to the plain list ("").
    public var correctionSearchQuery: String {
        if activeHeadphonesId != nil { return activeHeadphonesName }
        return output.kind == .bluetooth ? output.displayName : ""
    }

    /// What the correction sheet's "Replace from Find" searches for: the model
    /// the current correction was made for (same headphones, another
    /// measurement), else what the empty row would search. A blank model is no
    /// model. `requestFind` cleans it like a link's query.
    public var replaceSearchQuery: String {
        let stored = correction?.model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? correctionSearchQuery : stored
    }

    /// The sheet's "Replace from Find": open Find on `replaceSearchQuery`. The
    /// old correction stays until a new one is applied.
    public func replaceFromFindTapped() {
        requestFind(query: replaceSearchQuery)
    }

    /// What the CORRECTION row does when tapped: there is nothing to edit or
    /// remove without a correction, so it goes to Find, searching for
    /// `correctionSearchQuery`; with one it opens the correction's sheet. This
    /// row is the app's one place to start finding a correction.
    public enum CorrectionRowIntent: Equatable {
        case openFind
        case showCorrectionSheet
    }

    /// The CORRECTION row was tapped. Opening Find is done here (the root
    /// view reacts to `openFindRequests`); the sheet is the view's to show.
    @discardableResult
    public func correctionRowTapped() -> CorrectionRowIntent {
        guard correction != nil else {
            requestFind(query: correctionSearchQuery)
            return .openFind
        }
        return .showCorrectionSheet
    }

    /// The one trigger for "open Find": the empty CORRECTION row (with
    /// `correctionSearchQuery`), the sheet's "Replace from Find"
    /// (`replaceSearchQuery`; the old correction stays until a new one is
    /// applied) and a `timbre://find?q=` link or
    /// SpringBoard's new-device notification. The search text is cleaned by
    /// the link's rule (`RootTab.cleanFindQuery`).
    public func requestFind(query: String? = nil) {
        pendingFind = query.map(RootTab.cleanFindQuery) ?? ""
        openFindRequests += 1
    }

    /// The latest request's query ("" for none), once; nil when there is no
    /// request waiting. The root view takes it when the counter changes and
    /// when it first appears.
    public func takePendingFind() -> String? {
        defer { pendingFind = nil }
        return pendingFind
    }

    /// What a correction belongs to: the output and its active headphones
    /// (nil is Default). A sheet captures it when it opens, so a replug or a
    /// headphones switch under an open sheet can never retarget its actions.
    public struct CorrectionTarget: Equatable, Identifiable {
        public let deviceId: String
        public let headphonesId: String?
        public var id: String { deviceId + "/" + (headphonesId ?? "") }
    }

    public var correctionTarget: CorrectionTarget {
        CorrectionTarget(deviceId: output.deviceId, headphonesId: activeHeadphonesId)
    }

    public enum RemoveOutcome: Equatable {
        case removed
        /// The output or headphones changed since the target was captured;
        /// nothing was touched.
        case staleTarget
        /// The store refused; `status` says so.
        case failed
    }

    /// Removes the correction of `target` if it is still what plays; refuses
    /// (touching nothing) when the output or headphones have changed.
    public func removeCorrection(of target: CorrectionTarget) -> RemoveOutcome {
        guard target == correctionTarget else { return .staleTarget }
        return clearCorrection() ? .removed : .failed
    }

    /// The "Editing: Correction | Sound" switch is shown only when the
    /// playing output has a correction to edit.
    public var showsLayerSwitch: Bool { correction != nil }

    /// What "Check my setup" needs to know about this app's settings.
    public var diagnosticsContext: DiagnosticsContext {
        var off: Set<String> = []
        if !globals.audiomxd { off.insert("audiomxd") }
        if !globals.mediaserverd { off.insert("mediaserverd") }
        return DiagnosticsContext(
            masterOn: globals.enabled, outputOn: enabled, outputName: output.displayName,
            daemonsOff: off)
    }

    /// Writes a global, reads all of them back (the store clamps) and publishes.
    private func writeGlobal(_ phase: GesturePhase, _ write: (SettingsStoring) -> Void) {
        writeUnwritten()
        write(store)
        globals = store.globals()
        succeeded(phase)
    }

    // MARK: - Publishing

    /// After a successful write: clears the status (at a gesture's end, not
    /// mid-gesture, so a repeated publish failure doesn't flicker) and publishes.
    private func succeeded(_ phase: GesturePhase) {
        if phase == .ended { status = nil }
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
            if !ok { self?.status = .failure(Message.publishFailed) }
        }
    }
}
