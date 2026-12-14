#if canImport(TimbreStoreObjC)
    import TimbreStoreObjC
#endif

/// Caps on free text: a preset's name, and an imported correction's model and
/// source. The numbers are TMBStore's own (`TMBMaxPresetNameLength`,
/// `TMBMaxCorrectionTextLength`), which caps them again when it writes, so a
/// paste of a few hundred KB can never reach the store. Counted in UTF-16
/// units, as the store counts.
public enum TextLimits {
    public static let presetName = Int(TMBMaxPresetNameLength)
    public static let correctionText = Int(TMBMaxCorrectionTextLength)

    /// `text` cut to at most `limit` UTF-16 units, never splitting a character.
    public static func clipped(_ text: String, to limit: Int) -> String {
        guard text.utf16.count > limit else { return text }
        var units = 0
        var end = text.startIndex
        for index in text.indices {
            units += text[index].utf16.count
            if units > limit { break }
            end = text.index(after: index)
        }
        return String(text[..<end])
    }
}

/// The name shown for a Sound: TMBStore's rule
/// (`+[TMBStore soundNameForPresetId:storedName:]`). `storedName` is the name of the preset with that id, or nil
/// when there is none ("Untitled" for a blank name, "Custom" for a missing
/// device Custom preset, "Missing preset" otherwise).
public enum SoundNaming {
    public static func name(presetId: String, storedName: String?) -> String {
        TMBStore.soundName(forPresetId: presetId, storedName: storedName)
    }
}

/// The id of a device's own Custom preset: TMBStore's builder
/// (`+[TMBStore customPresetIdForDeviceId:headphonesId:]`), the one place the
/// shape lives. A nil `headphonesId` is Default's. Never parse or prefix-match
/// the result: a device id may contain "/".
public enum CustomPresetId {
    public static func make(deviceId: String, headphonesId: String?) -> String {
        TMBStore.customPresetId(forDeviceId: deviceId, headphonesId: headphonesId)
    }
}
