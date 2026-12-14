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
        let lines = [
            "- [](./S/N) by S",
            "- [N](./S/N) by",
            "- [N](./S/N)",
            "- [N](./S/N) on rig",
            "- [N](S/N by S",
            "- [N] (./S/N) by S",
            "- [\(long)](./S/\(long)) by S",
            "- [N](./S/N) by \(long)",
            "- [N](./S/N) by S on \(long)",
            "- [N](./a%2Fb/N) by S",
            "- [N](./S/N%0A) by S",
            "- [N\u{7}](./S/N%07) by S",
            "- [N](./S/N) by S\u{0}",
            "- [N](./S/N) by  S",
            "- [Other](./S/N) by S",
            "- [N](./S/N) by \u{200B}",
        ]
        let result = parse((lines + ["- [Ok](./S/Ok) by S"]).joined(separator: "\n"))
        XCTAssertEqual(
            result.entries, [AutoEqEntry(name: "Ok", source: "S", rig: nil, path: ["S", "Ok"])])
        XCTAssertEqual(result.skipped, lines.count)
    }

    func testFieldLimitsAreUTF8BytesAndBoundZalgo() {
        func line(name: String, source: String = "S", rig: String? = nil) -> String {
            let path = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
            return "- [\(name)](./S/\(path)) by \(source)" + (rig.map { " on \($0)" } ?? "")
        }
        // "é" is 2 bytes: 128 of them are 256 bytes (accepted), 129 are not.
        let fits = String(repeating: "é", count: 128)
        let over = String(repeating: "é", count: 129)
        XCTAssertEqual(parse(line(name: "x", source: fits)).entries.count, 1)
        XCTAssertEqual(parse(line(name: "x", source: over)).skipped, 1)
        XCTAssertEqual(parse(line(name: "x", rig: fits)).entries.count, 1)
        XCTAssertEqual(parse(line(name: "x", rig: over)).skipped, 1)
        XCTAssertEqual(parse(line(name: String(repeating: "x", count: 129))).entries.count, 1)
        // One grapheme of 100 001 scalars counts as 1 Character: bytes and the
        // per-grapheme cap both reject it, in any field.
        let zalgo = "a" + String(repeating: "\u{301}", count: 100_000)
        XCTAssertEqual(zalgo.count, 1)
        XCTAssertEqual(parse(line(name: zalgo)).skipped, 1)
        XCTAssertEqual(parse(line(name: "x", source: zalgo)).skipped, 1)
        XCTAssertEqual(parse(line(name: "x", rig: zalgo)).skipped, 1)
        // Short Zalgo: within the byte limit, caught by the 8-scalar cap.
        let nine = "a" + String(repeating: "\u{301}", count: 8)
        let eight = "a" + String(repeating: "\u{301}", count: 7)
        XCTAssertEqual(parse(line(name: "x", source: nine)).skipped, 1)
        XCTAssertEqual(parse(line(name: "x", source: eight)).entries.count, 1)
        XCTAssertEqual(parse(line(name: nine)).skipped, 1)
        // A bullet longer than 4 KB is not read at all.
        XCTAssertEqual(parse(line(name: "x") + String(repeating: " ", count: 4096)).skipped, 1)
    }

    func testZeroWidthIsKeptInThePathAndStrippedForDisplay() {
        let text =
            "- [Model X\u{200B}](./Lab/HMS%20over-ear/Model%20X%E2%80%8B) by Lab\u{2060} on HMS\n"
        let result = parse(text)
        XCTAssertEqual(
            result.entries,
            [
                AutoEqEntry(
                    name: "Model X", source: "Lab", rig: "HMS",
                    path: ["Lab", "HMS over-ear", "Model X\u{200B}"])
            ])
        let url = AutoEqPath.correctionURL(base: AutoEqPath.base, path: result.entries[0].path)
        XCTAssertTrue(
            url.absoluteString.hasSuffix(
                "Lab/HMS%20over-ear/Model%20X%E2%80%8B/Model%20X%E2%80%8B%20ParametricEQ.txt"),
            url.absoluteString)
        // Bidi marks and other format characters are still rejected in the text.
        for bad in ["\u{200E}", "\u{200F}", "\u{202E}", "\u{E0041}", "\u{AD}", "\u{9B}"] {
            XCTAssertEqual(parse("- [M](./S/M) by S\(bad)x").skipped, 1, bad.debugDescription)
        }
    }

    /// A hostile index can repeat a bullet. Equal entries would be equal
    /// SwiftUI ids in the results list, so only the first is kept; the
    /// repeat counts as skipped. Entries that differ in any field all stay.
    func testParseDropsDuplicateEntries() {
        let line = "- [Zeta One](./Lab%20Alpha/rig%20x/Zeta%20One) by Lab Alpha on rig"
        let other = "- [Zeta One](./Bench%20Beta/rig%20x/Zeta%20One) by Bench Beta on rig"
        let result = parse([line, line, other, line].joined(separator: "\n"))
        XCTAssertEqual(result.entries.map(\.source), ["Lab Alpha", "Bench Beta"])
        XCTAssertEqual(result.skipped, 2)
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
