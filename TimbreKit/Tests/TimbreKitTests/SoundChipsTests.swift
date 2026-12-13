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
                SoundChip(presetId: "user.1", title: "Late night", isSelected: false),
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
