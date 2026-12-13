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
        for string in ["timbre://", "timbre://eq", "TIMBRE://settings/x?y=1"] {
            let url = try XCTUnwrap(URL(string: string))
            XCTAssertEqual(RootTab(url: url), .eq, string)
        }
    }

    func testOtherSchemesAreIgnored() throws {
        for string in ["https://timbre.app", "prefs:root=Timbre", "file:///timbre"] {
            let url = try XCTUnwrap(URL(string: string))
            XCTAssertNil(RootTab(url: url), string)
        }
    }
}
