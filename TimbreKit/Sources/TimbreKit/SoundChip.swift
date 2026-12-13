/// One chip of the Sound row.
public struct SoundChip: Equatable {
    public var presetId: String
    public var title: String
    public var isSelected: Bool

    public init(presetId: String, title: String, isSelected: Bool) {
        self.presetId = presetId
        self.title = title
        self.isSelected = isSelected
    }
}

/// The Sound row's chips: "None" (the Flat built-in) first, then the other
/// presets in the model's order.
public enum SoundChips {
    public static let flatPresetId = "builtin.flat"
    public static let noneTitle = "None"

    /// The current Sound is always a selected chip, even when its preset is not
    /// in `presets` (an old store pointing at another device's Custom preset,
    /// or a missing one): it is then shown after "None", named `selectedName`.
    public static func chips(presets: [Preset], selectedId: String, selectedName: String)
        -> [SoundChip]
    {
        var chips = [
            SoundChip(
                presetId: flatPresetId, title: noneTitle, isSelected: selectedId == flatPresetId)
        ]
        let listed = selectedId == flatPresetId || presets.contains { $0.id == selectedId }
        if !listed {
            chips.append(SoundChip(presetId: selectedId, title: selectedName, isSelected: true))
        }
        for preset in presets where preset.id != flatPresetId {
            chips.append(
                SoundChip(
                    presetId: preset.id, title: preset.name, isSelected: preset.id == selectedId))
        }
        return chips
    }
}
