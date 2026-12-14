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
}
