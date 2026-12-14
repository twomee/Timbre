import XCTest

@testable import TimbreKit

final class AutoEqSearchTests: XCTestCase {
    private func entry(_ name: String) -> AutoEqEntry {
        AutoEqEntry(name: name, source: "S", rig: nil, path: ["S", name])
    }

    private func names(_ query: String, _ entries: [AutoEqEntry]) -> [String] {
        AutoEqSearch.search(query, in: entries).map(\.name)
    }

    func testSearchRanksExactThenPrefixThenRest() {
        let entries = [
            "Acme HD 600 Pro", "Old Acme HD 600", "Acme HD 600", "Acme HD 6000", "Other",
        ].map(entry)
        XCTAssertEqual(
            names("acme hd 600", entries),
            ["Acme HD 600", "Acme HD 600 Pro", "Acme HD 6000", "Old Acme HD 600"])
    }

    func testSearchAllWordsCaseAndDiacriticInsensitive() {
        let entries = ["Bëyer DT 770", "Beyer DT 990", "DT 770 Studio", "Café Model"].map(entry)
        XCTAssertEqual(names("BEYER 770", entries), ["Bëyer DT 770"])
        XCTAssertEqual(names("  770   dt ", entries), ["Bëyer DT 770", "DT 770 Studio"])
        XCTAssertEqual(names("cafe", entries), ["Café Model"])
        XCTAssertEqual(names("beyer nope", entries), [])
        XCTAssertEqual(names("", entries), [])
        XCTAssertEqual(names("   ", entries), [])
    }

    func testSearchCapsAt50() {
        let entries = (0..<120).map { entry("Model \($0)") }
        XCTAssertEqual(AutoEqSearch.search("model", in: entries).count, 50)
        XCTAssertEqual(AutoEqSearch.search("model", in: entries, limit: 7).count, 7)
        XCTAssertEqual(
            AutoEqSearch.search("model", in: entries).first?.name, "Model 0",
            "ties keep index order")
        XCTAssertEqual(AutoEqSearch.search("model", in: entries, limit: 0), [])
    }

    func testSearchMatchesSourceAgnosticDuplicates() {
        let a = AutoEqEntry(name: "Same", source: "A", rig: nil, path: ["A", "Same"])
        let b = AutoEqEntry(name: "Same", source: "B", rig: "r", path: ["B", "r", "Same"])
        XCTAssertEqual(AutoEqSearch.search("same", in: [a, b]), [a, b])
    }
}
