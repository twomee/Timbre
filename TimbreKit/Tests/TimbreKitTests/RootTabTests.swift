import XCTest

@testable import TimbreKit

final class RootTabTests: XCTestCase {
    func testTabsAreInOnScreenOrder() {
        XCTAssertEqual(RootTab.allCases.map(\.title), ["EQ", "Find", "Outputs", "Settings"])
    }

    func testEveryTabHasASymbol() {
        for tab in RootTab.allCases {
            XCTAssertFalse(tab.systemImage.isEmpty, "\(tab)")
        }
    }

    func testTimbreSchemeOpensEQ() throws {
        for string in ["timbre://", "timbre://eq", "TIMBRE://settings/x?y=1", "timbre:find"] {
            let url = try XCTUnwrap(URL(string: string))
            XCTAssertEqual(RootTab(url: url), .eq, string)
            XCTAssertNil(RootTab.findQuery(in: url), string)
        }
    }

    func testDeepLinkFindQueryParsedAndCapped() throws {
        let cases: [(String, String?)] = [
            ("timbre://find?q=KZ%20ZSN", "KZ ZSN"),
            ("TIMBRE://FIND?q=HD+800", "HD 800"),  // "+" from a form encoder is a space
            ("timbre://find?q=Model%2B", "Model+"),  // an encoded "+" stays
            ("timbre://find?x=1&q=%20%20Moondrop%0A%20", "Moondrop"),
            ("timbre://find?q=a%00b%1Fc", "abc"),
            ("timbre://find", ""),
            ("timbre://find?q=", ""),
            ("timbre://find/?q=AirPods", "AirPods"),
        ]
        for (string, query) in cases {
            let url = try XCTUnwrap(URL(string: string), string)
            XCTAssertEqual(RootTab(url: url), .find, string)
            XCTAssertEqual(RootTab.findQuery(in: url), query, string)
        }

        let long = String(repeating: "é", count: 300)
        let encoded = try XCTUnwrap(
            long.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed))
        let capped = RootTab.findQuery(in: try XCTUnwrap(URL(string: "timbre://find?q=\(encoded)")))
        XCTAssertEqual(capped, String(repeating: "é", count: 128))

        // A grapheme stacked with combining marks counts by its scalars, so a
        // link cannot smuggle a huge string in as "one character".
        let zalgo = "a" + String(repeating: "\u{0301}", count: 10_000)
        let zalgoURL = try XCTUnwrap(
            URL(
                string: "timbre://find?q="
                    + zalgo.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!))
        let clipped = try XCTUnwrap(RootTab.findQuery(in: zalgoURL))
        XCTAssertLessThanOrEqual(clipped.unicodeScalars.count, 128)
        XCTAssertLessThanOrEqual(clipped.count, 128)
    }

    func testOtherSchemesAreIgnored() throws {
        for string in ["https://timbre.app", "prefs:root=Timbre", "file:///timbre"] {
            let url = try XCTUnwrap(URL(string: string))
            XCTAssertNil(RootTab(url: url), string)
        }
    }
}
