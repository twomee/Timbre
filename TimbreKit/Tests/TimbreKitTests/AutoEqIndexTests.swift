import XCTest

@testable import TimbreKit

/// Synthetic index lines in the AutoEq INDEX.md format; no real data.
enum AutoEqFixtures {
    static let index = """
        # Index
        This is a synthetic list of made-up models for tests.

        - [Zeta One](./Lab%20Alpha/rig%20x/Zeta%20One) by Lab Alpha on rig
        - [Zeta Two](./Bench%20Beta/over-ear/Zeta%20Two) by Bench Beta
        - not a link at all
        - [Escaper](./Lab%20Alpha/rig%20x/%2E%2E) by Lab Alpha on rig
        - [Zeta Three](./Lab%20Alpha/rig%20x/Zeta%20Three) by Lab Alpha on rig

        """
}

final class AutoEqIndexTests: XCTestCase {
    private func parse(_ text: String) -> (entries: [AutoEqEntry], skipped: Int) {
        AutoEqIndex.parse(Data(text.utf8))
    }

    func testParseIndexLines() {
        let crlf = AutoEqFixtures.index.replacingOccurrences(of: "\n", with: "\r\n")
        for text in [AutoEqFixtures.index, crlf] {
            let result = parse(text)
            XCTAssertEqual(
                result.entries,
                [
                    AutoEqEntry(
                        name: "Zeta One", source: "Lab Alpha", rig: "rig",
                        path: ["Lab Alpha", "rig x", "Zeta One"]),
                    AutoEqEntry(
                        name: "Zeta Two", source: "Bench Beta", rig: nil,
                        path: ["Bench Beta", "over-ear", "Zeta Two"]),
                    AutoEqEntry(
                        name: "Zeta Three", source: "Lab Alpha", rig: "rig",
                        path: ["Lab Alpha", "rig x", "Zeta Three"]),
                ])
            // The bullet without a link and the traversal; header and prose are not bullets.
            XCTAssertEqual(result.skipped, 2)
        }
    }

    func testParseSkipsMalformedBullets() {
        let long = String(repeating: "n", count: 10 * 1024)
        let text = """
            - [](./S/M) by S
            - [Name](./S/M) by
            - [Name](./S/M)
            - [Name](./S/M) on rig
            - [Name](S/M by S
            - [Name] (./S/M) by S
            - [\(long)](./S/M) by S
            - [Name](./S/M) by \(long)
            - [Name](./S/M) by S on \(long)
            - [Name](./a%2Fb/c) by S
            - [Name](./S/M%0A) by S
            - [Na\u{7}me](./S/M) by S
            - [Name](./S/M) by S\u{0}
            - [Ok](./S/Ok) by S
            """
        let result = parse(text)
        XCTAssertEqual(
            result.entries, [AutoEqEntry(name: "Ok", source: "S", rig: nil, path: ["S", "Ok"])])
        XCTAssertEqual(result.skipped, 13)
    }

    func testParseKeepsParenthesesInNamesAndPaths() {
        let result = parse("- [M (2020) v2](./S/r/M%20(2020)%20v2) by S (old) on r 1\n")
        XCTAssertEqual(
            result.entries,
            [
                AutoEqEntry(
                    name: "M (2020) v2", source: "S (old)", rig: "r 1",
                    path: ["S", "r", "M (2020) v2"])
            ])
        XCTAssertEqual(result.skipped, 0)
    }

    func testParseRejectsNonUTF8() {
        let result = AutoEqIndex.parse(Data([0x2D, 0x20, 0xFF, 0xFE]))
        XCTAssertEqual(result.entries, [])
        XCTAssertEqual(result.skipped, 0)
    }

    func testParseToleratesBOMAndEmptyInput() {
        XCTAssertEqual(AutoEqIndex.parse(Data()).entries, [])
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data("- [A](./S/A) by S".utf8))
        XCTAssertEqual(AutoEqIndex.parse(data).entries.map(\.name), ["A"])
    }

    func testSourcesAreUniqueInFirstSeenOrder() {
        let entries = parse(AutoEqFixtures.index).entries
        XCTAssertEqual(AutoEqIndex.sources(in: entries), ["Lab Alpha", "Bench Beta"])
    }
}
