import Foundation
import TimbreStoreObjC

@testable import TimbreKit

/// An in-memory store with the semantics of docs/STORE.md: per-device profiles
/// with kind defaults, built-in and user presets, corrections, remembered
/// outputs, and headphones (the Sound and Correction follow the active entry).
final class FakeStore: SettingsStoring {
    struct Headphones: Equatable {
        var id: String
        var name: String
        var soundPresetId: String?
        var correction: Correction?
    }

    struct Profile: Equatable {
        var enabled: Bool?
        var soundPresetId: String?
        var correction: Correction?
        var headphones: [Headphones] = []
        var activeHeadphones: String?

        /// The active entry's index; nil for Default (absent or stale).
        var activeIndex: Int? {
            guard let active = activeHeadphones else { return nil }
            return headphones.firstIndex { $0.id == active }
        }

        /// The Sound of the active headphones, or Default's.
        var activeSound: String? {
            get { activeIndex.map { headphones[$0].soundPresetId } ?? soundPresetId }
            set {
                if let index = activeIndex {
                    headphones[index].soundPresetId = newValue
                } else {
                    soundPresetId = newValue
                }
            }
        }

        var activeCorrection: Correction? {
            get { activeIndex.map { headphones[$0].correction } ?? correction }
            set {
                if let index = activeIndex {
                    headphones[index].correction = newValue
                } else {
                    correction = newValue
                }
            }
        }
    }

    /// Everything the store holds, so a test can assert "nothing was written".
    struct Snapshot: Equatable {
        var profiles: [String: Profile]
        var userPresets: [Preset]
        var hidden: Set<String>
    }

    static let isoBands: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static func tenBand(_ gains: [Double]) -> [EQFilter] {
        zip(isoBands, gains).map { EQFilter(type: .peak, freq: $0, gain: $1, q: 1.41) }
    }

    let builtins: [Preset] = [
        Preset(id: "builtin.flat", name: "Flat", filters: tenBand(Array(repeating: 0, count: 10))),
        Preset(
            id: "builtin.bass-boost", name: "Bass Boost",
            filters: tenBand([6, 5, 4, 2, 0, 0, 0, 0, 0, 0])),
    ]
    var global = GlobalSettings()

    var profiles: [String: Profile] = [:]
    var users: [Preset] = []
    var seen: [RememberedOutput] = []
    var hidden: Set<String> = []
    private var nextId = 0

    /// Writes of a filter layer (a Sound preset's filters or a correction),
    /// the costly cfprefsd writes a drag makes.
    private(set) var layerWrites = 0
    /// Decodes of `presets.user`, as the real store makes them: every
    /// `userPresets()` and every filter lookup of a user preset.
    private(set) var userPresetDecodes = 0

    var snapshot: Snapshot { Snapshot(profiles: profiles, userPresets: users, hidden: hidden) }

    func profile(deviceId: String, kind: OutputKind) -> ProfileState {
        let stored = profiles[deviceId]
        return ProfileState(
            enabled: stored?.enabled ?? (kind != .speaker),
            soundPresetId: stored?.activeSound ?? "builtin.flat",
            headphonesId: stored?.activeIndex.map { stored?.headphones[$0].id } ?? nil)
    }

    private func update(_ deviceId: String, kind: OutputKind, _ body: (inout Profile) -> Void) {
        guard !deviceId.isEmpty else { return }
        var profile = profiles[deviceId] ?? Profile(enabled: kind != .speaker)
        body(&profile)
        profiles[deviceId] = profile
    }

    func setProfileEnabled(_ enabled: Bool, deviceId: String, kind: OutputKind) {
        update(deviceId, kind: kind) { $0.enabled = enabled }
    }

    func setSoundPresetId(_ presetId: String, deviceId: String, kind: OutputKind) {
        guard !presetId.isEmpty else { return }
        update(deviceId, kind: kind) { $0.activeSound = presetId }
    }

    func correction(deviceId: String) -> Correction? { profiles[deviceId]?.activeCorrection }

    /// Makes every non-nil correction write fail, as a store that refuses it.
    var refusesCorrections = false
    /// Makes removing a correction fail.
    var refusesCorrectionClears = false

    func setCorrection(_ correction: Correction?, deviceId: String, kind: OutputKind) -> Bool {
        layerWrites += 1
        guard let correction else {
            if refusesCorrectionClears { return false }
            if profiles[deviceId] != nil { profiles[deviceId]?.activeCorrection = nil }
            return true
        }
        // A correction with no enabled filter is refused and the stored one kept.
        guard !refusesCorrections, correction.filters.contains(where: \.enabled) else {
            return false
        }
        update(deviceId, kind: kind) { $0.activeCorrection = correction }
        return true
    }

    func builtinPresets() -> [Preset] { builtins }
    func userPresets() -> [Preset] {
        userPresetDecodes += 1
        return users
    }

    func filters(presetId: String) -> [EQFilter]? {
        if let builtin = builtins.first(where: { $0.id == presetId }) { return builtin.filters }
        userPresetDecodes += 1
        return users.first { $0.id == presetId }?.filters
    }

    func addUserPreset(name: String, filters: [EQFilter]) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !filters.isEmpty else { return nil }
        nextId += 1
        let id = "user.\(nextId)"
        users.append(Preset(id: id, name: trimmed, filters: filters))
        return id
    }

    func setUserPresetFilters(_ filters: [EQFilter], presetId: String, nameIfNew: String) -> Bool {
        layerWrites += 1
        guard presetId.hasPrefix("user."), presetId.count > "user.".count else { return false }
        if let index = users.firstIndex(where: { $0.id == presetId }) {
            users[index].filters = filters
            return true
        }
        let trimmed = nameIfNew.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        users.append(Preset(id: presetId, name: trimmed, filters: filters))
        return true
    }

    func renameUserPreset(_ presetId: String, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = users.firstIndex(where: { $0.id == presetId }) else {
            return false
        }
        users[index].name = trimmed
        return true
    }

    func deleteUserPreset(_ presetId: String) -> Bool {
        guard users.contains(where: { $0.id == presetId }) else { return false }
        users.removeAll { $0.id == presetId }
        for (id, profile) in profiles {
            if profile.soundPresetId == presetId { profiles[id]?.soundPresetId = nil }
            for index in profile.headphones.indices
            where profile.headphones[index].soundPresetId == presetId {
                profiles[id]?.headphones[index].soundPresetId = nil
            }
        }
        return true
    }

    // MARK: - Headphones

    /// Makes every headphones write fail, as a store that refuses it.
    var refusesHeadphonesWrites = false

    func headphones(deviceId: String) -> [HeadphonesInfo] {
        (profiles[deviceId]?.headphones ?? []).map { HeadphonesInfo(id: $0.id, name: $0.name) }
    }

    func addHeadphones(named name: String, deviceId: String, kind: OutputKind) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refusesHeadphonesWrites, !trimmed.isEmpty, !deviceId.isEmpty else { return nil }
        nextId += 1
        let id = "hp.\(nextId)"
        update(deviceId, kind: kind) {
            $0.headphones.append(Headphones(id: id, name: trimmed))
            $0.activeHeadphones = id
        }
        return id
    }

    func renameHeadphones(_ id: String, to name: String, deviceId: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refusesHeadphonesWrites, !trimmed.isEmpty,
            let index = profiles[deviceId]?.headphones.firstIndex(where: { $0.id == id })
        else { return false }
        profiles[deviceId]?.headphones[index].name = trimmed
        return true
    }

    func deleteHeadphones(_ id: String, deviceId: String) -> Bool {
        guard !refusesHeadphonesWrites,
            profiles[deviceId]?.headphones.contains(where: { $0.id == id }) == true
        else { return false }
        profiles[deviceId]?.headphones.removeAll { $0.id == id }
        if profiles[deviceId]?.activeHeadphones == id { profiles[deviceId]?.activeHeadphones = nil }
        _ = deleteUserPreset(TMBStore.customPresetId(forDeviceId: deviceId, headphonesId: id))
        return true
    }

    func setActiveHeadphones(_ id: String?, deviceId: String, kind: OutputKind) -> Bool {
        guard !refusesHeadphonesWrites, !deviceId.isEmpty else { return false }
        guard let id else {
            if profiles[deviceId] != nil { profiles[deviceId]?.activeHeadphones = nil }
            return true
        }
        guard profiles[deviceId]?.headphones.contains(where: { $0.id == id }) == true else {
            return false
        }
        profiles[deviceId]?.activeHeadphones = id
        return true
    }

    func rememberedOutputs() -> [RememberedOutput] {
        seen.filter { !hidden.contains($0.deviceId) }
    }

    func forget(deviceId: String) {
        guard !deviceId.isEmpty else { return }
        profiles[deviceId] = nil
        hidden.insert(deviceId)
    }

    func globals() -> GlobalSettings { global }

    /// Makes every master-switch write a no-op, as a store that lost it.
    var refusesMasterWrites = false
    func setMasterEnabled(_ on: Bool) {
        guard !refusesMasterWrites else { return }
        global.enabled = on
    }
    func setAutoPreamp(_ on: Bool) { global.autoPreamp = on }

    func setPreamp(_ db: Double) {
        guard db.isFinite else { return }
        global.preamp = min(
            max(db, GlobalSettings.preampRange.lowerBound), GlobalSettings.preampRange.upperBound)
    }

    func setTarget(_ target: ProcessingTarget) { global.target = target }
    func setAudiomxd(_ on: Bool) { global.audiomxd = on }
    func setMediaserverd(_ on: Bool) { global.mediaserverd = on }
    func setVerbose(_ on: Bool) { global.verbose = on }

    /// Makes every offerCorrectionForNewDevices write a no-op.
    var refusesOfferWrites = false
    func setOfferCorrectionForNewDevices(_ on: Bool) {
        guard !refusesOfferWrites else { return }
        global.offerCorrectionForNewDevices = on
    }
}

/// The app-local new-device memory, in memory: dismissed banners in order,
/// and the permission card's "Not now".
final class InMemoryBannerDismissals: NewDeviceBannerDismissals, NotificationCardMemory {
    private(set) var ids: [String] = []
    var cardDismissed = false

    func isDismissed(deviceId: String) -> Bool { ids.contains(deviceId) }

    func dismiss(deviceId: String) {
        if !ids.contains(deviceId) { ids.append(deviceId) }
    }
}

/// The only way to publish is the coalescing entry point, as in
/// TMBPublisher: a request reads the route (`route`) when it runs. With
/// `holdsRequests`, requests wait (as behind a busy publish lock) and
/// `runHeld()` runs them as the real queue does: all waiting requests become
/// one publish. `onPublish` runs at publish time, to look at the store then.
final class RecordingPublisher: Publishing {
    var route: () -> OutputInfo = { .speaker }
    var result = true
    var holdsRequests = false
    var onPublish: ((OutputInfo) -> Void)?
    private(set) var requests = 0
    var published: [OutputInfo] = []
    private var held: [(Bool) -> Void] = []

    func publishCurrentOutput(completion: @escaping (Bool) -> Void) {
        requests += 1
        held.append(completion)
        if !holdsRequests { runHeld() }
    }

    func runHeld() {
        guard let last = held.last else { return }
        held.removeAll()
        let output = route()
        published.append(output)
        onPublish?(output)
        last(result)  // coalesced requests' completions are dropped
    }
}

/// An output provider a test sets by hand, then fires `onChange` like a route change.
final class FakeOutputs: OutputProviding {
    var output: OutputInfo
    var onChange: (() -> Void)?

    init(_ output: OutputInfo) { self.output = output }

    func current() -> OutputInfo { output }

    func routeChanged(to output: OutputInfo) {
        self.output = output
        onChange?()
    }
}

/// A manual clock and scheduler: time moves only when a test calls `advance`,
/// which runs the actions that fall due, in time order.
final class ManualClock: ThrottleClock, ThrottleScheduler {
    private final class Work: ScheduledWork {
        let due: TimeInterval
        let action: () -> Void
        var cancelled = false

        init(due: TimeInterval, action: @escaping () -> Void) {
            self.due = due
            self.action = action
        }

        func cancel() { cancelled = true }
    }

    private(set) var time: TimeInterval = 0
    private var queue: [Work] = []

    var pendingCount: Int { queue.filter { !$0.cancelled }.count }

    func now() -> TimeInterval { time }

    func schedule(after delay: TimeInterval, _ action: @escaping () -> Void) -> ScheduledWork {
        let work = Work(due: time + max(0, delay), action: action)
        queue.append(work)
        return work
    }

    func advance(by delta: TimeInterval) {
        let end = time + delta
        while let next = queue.filter({ !$0.cancelled && $0.due <= end }).min(by: {
            $0.due < $1.due
        }) {
            queue.removeAll { $0 === next }
            time = next.due
            next.action()
        }
        queue.removeAll { $0.cancelled }
        time = end
    }
}

extension OutputInfo {
    static let airPods = OutputInfo(
        deviceId: "bt.AA-BB", kind: .bluetooth, displayName: "AirPods", isCallRoute: false)
}
