import XCTest

@testable import TimbreKit

final class AutoEqPathTests: XCTestCase {
    private let base = URL(
        string: "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/")!

    func testValidatePathRejectsTraversalAndEncodedSlash() {
        let rejected = [
            "./a/../b",
            "./a/%2E%2E/b",
            "./a/%2e/b",
            "./a%2Fb/c",
            "./a%2fb/c",
            "./a%5Cb/c",
            "./a\\b/c",
            "./a/b%00c",
            "./a/b%0Ac",
            "./a",
            "./a//b",
            "./a/b/",
            "/a/b",
            "./a/b/c/d",
            "./a/b%ZZ",
            "",
            "./",
            "./a/" + String(repeating: "x", count: 512),
        ]
        for raw in rejected {
            XCTAssertNil(AutoEqPath.validate(raw), raw)
        }
    }

    func testValidatePathAcceptsTwoAndThreeSegments() {
        XCTAssertEqual(
            AutoEqPath.validate("./crinacle/711%20in-ear/1Custom%20SA02"),
            ["crinacle", "711 in-ear", "1Custom SA02"])
        XCTAssertEqual(
            AutoEqPath.validate("./Headphone.com%20Legacy/AKG%20K240%20MKII"),
            ["Headphone.com Legacy", "AKG K240 MKII"])
        // Without the leading "./" too, and with non-ASCII names.
        XCTAssertEqual(
            AutoEqPath.validate("Src/over-ear/B%C3%A9y%C3%A9r%20(2020)"),
            ["Src", "over-ear", "Béyér (2020)"])
        // Exactly 512 decoded characters is allowed.
        let long = String(repeating: "x", count: 510)
        XCTAssertEqual(AutoEqPath.validate("./a/" + long), ["a", long])
    }

    func testCorrectionURLEncodesSpaces() {
        let url = AutoEqPath.correctionURL(
            base: base, path: ["crinacle", "711 in-ear", "1Custom SA02"])
        XCTAssertEqual(
            url.absoluteString,
            "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/"
                + "crinacle/711%20in-ear/1Custom%20SA02/1Custom%20SA02%20ParametricEQ.txt")
    }

    func testCorrectionURLEncodesReservedCharacters() {
        let url = AutoEqPath.correctionURL(base: base, path: ["S", "A?B#C%D"])
        XCTAssertEqual(
            url.absoluteString,
            "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/"
                + "S/A%3FB%23C%25D/A%3FB%23C%25D%20ParametricEQ.txt")
        XCTAssertEqual(url.host, "raw.githubusercontent.com")
    }

    func testIndexURLIsUnderTheBase() {
        XCTAssertEqual(
            AutoEqPath.indexURL(base: base).absoluteString,
            "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/INDEX.md")
        XCTAssertEqual(
            AutoEqPath.base.absoluteString,
            "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/")
    }

    func testDoubleEncodingStaysLiteral() throws {
        let path = try XCTUnwrap(AutoEqPath.validate("./S/%252e%252e"))
        XCTAssertEqual(path, ["S", "%2e%2e"])
        XCTAssertEqual(
            AutoEqPath.correctionURL(base: base, path: path).absoluteString,
            base.absoluteString + "S/%252e%252e/%252e%252e%20ParametricEQ.txt")
    }

    func testUnicodeDotsAndSlashesAreLiteralNames() throws {
        // U+FF0E fullwidth dot, U+2024 one-dot leader, U+2215 division slash:
        // no server on the path normalises them, so they are plain names.
        let path = try XCTUnwrap(AutoEqPath.validate("./S/%EF%BC%8E%EF%BC%8E"))
        XCTAssertEqual(path, ["S", "\u{FF0E}\u{FF0E}"])
        let url = AutoEqPath.correctionURL(base: base, path: path)
        XCTAssertTrue(url.absoluteString.hasPrefix(base.absoluteString + "S/%EF%BC%8E%EF%BC%8E/"))
        XCTAssertNotNil(AutoEqPath.validate("./S/a%E2%88%95b"))
        XCTAssertNotNil(AutoEqPath.validate("./S/%E2%80%A4%E2%80%A4"))
    }

    func testRejectsBidiC1AndFormatCharacters() {
        let rejected = [
            "%E2%80%AE",  // U+202E right-to-left override
            "%E2%80%AA",  // U+202A
            "%E2%81%A6",  // U+2066 isolate
            "%D8%9C",  // U+061C Arabic letter mark
            "%E2%80%8E",  // U+200E LRM
            "%E2%80%8F",  // U+200F RLM
            "%C2%9B",  // U+009B C1 CSI
            "%C2%85",  // U+0085 C1 NEL
            "%C2%AD",  // U+00AD soft hyphen
            "%E1%A0%8E",  // U+180E
            "%E2%81%A1",  // U+2061
            "%EF%BF%B9",  // U+FFF9
            "%F3%A0%81%81",  // U+E0041 tag
            "%7F",  // DEL
        ]
        for scalar in rejected {
            XCTAssertNil(AutoEqPath.validate("./S/M" + scalar + "x"), scalar)
        }
    }

    func testZeroWidthAllowlistInSegments() {
        for scalar in ["%E2%80%8B", "%E2%80%8C", "%E2%80%8D", "%E2%81%A0", "%EF%BB%BF"] {
            XCTAssertNotNil(AutoEqPath.validate("./S/Model" + scalar), scalar)
        }
        // Empty, "." or ".." once the zero-width characters are removed.
        for raw in ["./S/%E2%80%8B", "./S/.%E2%80%8B.", "./S/%E2%81%A0.", "./%EF%BB%BF/M"] {
            XCTAssertNil(AutoEqPath.validate(raw), raw)
        }
    }

    func testAtAndColonKeepTheHost() throws {
        let path = try XCTUnwrap(AutoEqPath.validate("./a@evil.com:80/b:c@d"))
        let url = AutoEqPath.correctionURL(base: base, path: path)
        XCTAssertEqual(url.host, "raw.githubusercontent.com")
        XCTAssertNil(url.port)
        XCTAssertTrue(url.absoluteString.hasPrefix(base.absoluteString))
    }

    func testLengthIsUTF8BytesAndBoundsZalgo() {
        // 255 two-byte "é" plus "a/" is 512 bytes; one more byte is over.
        let fits = String(repeating: "%C3%A9", count: 255)
        XCTAssertNotNil(AutoEqPath.validate("./a/" + fits))
        XCTAssertNil(AutoEqPath.validate("./ab/" + fits))
        // One grapheme, 100 001 scalars: 1 Character, 200 001 bytes.
        let zalgo = "a" + String(repeating: "%CC%81", count: 100_000)
        XCTAssertNil(AutoEqPath.validate("./S/" + zalgo))
        // Short Zalgo: 9 scalars in one grapheme is over the cap, 8 is not.
        XCTAssertNil(AutoEqPath.validate("./S/a" + String(repeating: "%CC%81", count: 8)))
        XCTAssertNotNil(AutoEqPath.validate("./S/a" + String(repeating: "%CC%81", count: 7)))
    }
}
