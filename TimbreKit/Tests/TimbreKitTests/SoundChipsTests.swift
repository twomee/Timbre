import XCTest

@testable import TimbreKit

final class SoundChipsTests: XCTestCase {
    private let presets = [
        Preset(id: "builtin.flat", name: "Flat", filters: []),
        Preset(id: "builtin.bass-boost", name: "Bass Boost", filters: []),
        Preset(id: "user.1", name: "Late night", filters: []),
    ]

    func testNoneStandsForFlatAndComesFirst() {
        let chips = SoundChips.chips(
            presets: presets, selectedId: "builtin.flat", selectedName: "Flat")
        XCTAssertEqual(
            chips,
            [
                SoundChip(presetId: "builtin.flat", title: "None", isSelected: true),
                SoundChip(presetId: "builtin.bass-boost", title: "Bass Boost", isSelected: false),
                SoundChip(
                    presetId: "user.1", title: "Late night", isSelected: false, canRename: true,
                    canDelete: true),
            ])
    }

    func testSelectedPresetIsMarked() {
        let chips = SoundChips.chips(
            presets: presets, selectedId: "user.1", selectedName: "Late night")
        XCTAssertEqual(chips.filter(\.isSelected).map(\.presetId), ["user.1"])
    }

    func testCurrentSoundMissingFromTheListStillShowsSelected() {
        // An old store points at another device's Custom preset (hidden from `presets`).
        let chips = SoundChips.chips(
            presets: presets, selectedId: "user.custom.speaker", selectedName: "Custom")
        XCTAssertEqual(
            chips[1], SoundChip(presetId: "user.custom.speaker", title: "Custom", isSelected: true))
        XCTAssertEqual(chips.count, 4)
        XCTAssertEqual(chips.filter(\.isSelected).count, 1)
    }
}

final class SoundChipEditingTests: XCTestCase {
    private let presets = [
        Preset(id: "builtin.flat", name: "Flat", filters: []),
        Preset(id: "builtin.bass-boost", name: "Bass Boost", filters: []),
        Preset(id: "user.1", name: "Late night", filters: []),
        Preset(id: "user.custom.speaker", name: "Custom", filters: []),
        Preset(id: "user.2", name: "  ", filters: []),
    ]

    private func chip(_ id: String, selected: String = "builtin.flat") -> SoundChip? {
        SoundChips.chips(presets: presets, selectedId: selected, selectedName: "X")
            .first { $0.presetId == id }
    }

    func testUserPresetsCanBeRenamedAndDeleted() {
        XCTAssertEqual(chip("user.1")?.canRename, true)
        XCTAssertEqual(chip("user.1")?.canDelete, true)
    }

    func testBuiltinsCanBeNeitherRenamedNorDeleted() {
        for id in ["builtin.flat", "builtin.bass-boost"] {
            XCTAssertEqual(chip(id)?.canRename, false, id)
            XCTAssertEqual(chip(id)?.canDelete, false, id)
        }
    }

    /// The device's Custom preset is the scratch copy every built-in edit
    /// writes to: deleting it is fine, renaming it would let the next edit of
    /// a built-in overwrite the renamed Sound ("Save as…" names a copy instead).
    func testCustomCanBeDeletedButNotRenamed() {
        XCTAssertEqual(chip("user.custom.speaker")?.canRename, false)
        XCTAssertEqual(chip("user.custom.speaker")?.canDelete, true)
    }

    func testUnlistedSelectedSoundIsNotEditable() {
        let chip = chip("user.custom.other", selected: "user.custom.other")
        XCTAssertEqual(chip?.canRename, false)
        XCTAssertEqual(chip?.canDelete, false)
    }

    func testBlankNameReadsUntitledAsInThePane() {
        XCTAssertEqual(chip("user.2")?.title, "Untitled")
    }
}
