/// One chip of the Sound row.
public struct SoundChip: Equatable {
    public var presetId: String
    public var title: String
    public var isSelected: Bool
    /// Offers "Rename…": a named user preset.
    public var canRename: Bool
    /// Offers "Delete…": any user preset in the list, the device's Custom included.
    public var canDelete: Bool

    public init(
        presetId: String, title: String, isSelected: Bool, canRename: Bool = false,
        canDelete: Bool = false
    ) {
        self.presetId = presetId
        self.title = title
        self.isSelected = isSelected
        self.canRename = canRename
        self.canDelete = canDelete
    }
}

/// The Sound row's chips: "None" (the Flat built-in) first, then the other
/// presets in the model's order.
public enum SoundChips {
    public static let flatPresetId = "builtin.flat"
    public static let noneTitle = "None"
    static let customPrefix = "user.custom."

    /// The current Sound is always a selected chip, even when its preset is not
    /// in `presets` (an old store pointing at another device's Custom preset,
    /// or a missing one): it is then shown after "None", named `selectedName`,
    /// and offers no edits.
    ///
    /// The device's Custom preset can be deleted but not renamed: every edit of
    /// a built-in writes to it, so a renamed Custom would be overwritten by the
    /// next one ("Save as…" names a copy instead).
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
            let isUser = !preset.isBuiltin
            chips.append(
                SoundChip(
                    presetId: preset.id,
                    title: SoundNaming.name(presetId: preset.id, storedName: preset.name),
                    isSelected: preset.id == selectedId,
                    canRename: isUser && !preset.id.hasPrefix(customPrefix),
                    canDelete: isUser))
        }
        return chips
    }
}
