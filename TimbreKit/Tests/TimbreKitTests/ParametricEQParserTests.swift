import XCTest

@testable import TimbreKit

final class ParametricEQParserTests: XCTestCase {
    private let sample = """
        Preamp: -6.5 dB
        Filter 1: ON LSC Fc 105 Hz Gain -2.5 dB Q 0.70
        Filter 2: ON PK Fc 224 Hz Gain -2.8 dB Q 0.41
        """

    private func parse(_ text: String) throws -> ParsedCorrection {
        try ParametricEQParser.parse(Data(text.utf8))
    }

    func testParsesAutoEqSample() throws {
        let parsed = try parse(sample)
        XCTAssertEqual(parsed.preampDb, -6.5)
        XCTAssertEqual(parsed.filters.count, 2)
        XCTAssertEqual(
            parsed.filters[0],
            EQFilter(type: .lowShelf, freq: 105, gain: -2.5, q: 0.70, enabled: true))
        XCTAssertEqual(
            parsed.filters[1], EQFilter(type: .peak, freq: 224, gain: -2.8, q: 0.41, enabled: true))
    }

    func testCRLFAndBOM() throws {
        let crlf = sample.replacingOccurrences(of: "\n", with: "\r\n")
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data(crlf.utf8))
        let parsed = try ParametricEQParser.parse(data)
        XCTAssertEqual(parsed, try parse(sample))
    }

    func testOffFiltersSkipped() throws {
        let parsed = try parse(sample + "\nFilter 3: OFF PK Fc 1000 Hz Gain 3 dB Q 1")
        XCTAssertEqual(parsed.filters.count, 2)
    }

    func testShortSpellings() throws {
        let parsed = try parse(
            """
            Filter 1: ON LS Fc 100 Hz Gain 1 dB Q 0.7
            Filter 2: ON HS Fc 8000 Hz Gain -1 dB Q 0.7
            """)
        XCTAssertEqual(parsed.filters.map(\.type), [.lowShelf, .highShelf])
    }

    func testPassFilters() throws {
        let parsed = try parse(
            """
            Filter 1: ON LPQ Fc 9000 Hz Q 0.9
            Filter 2: ON HP Fc 30 Hz
            Filter 3: ON HPQ Fc 40 Hz Q 0.5
            Filter 4: ON LP Fc 8000 Hz
            """)
        XCTAssertEqual(parsed.filters.map(\.type), [.lowPass, .highPass, .highPass, .lowPass])
        XCTAssertEqual(parsed.filters[0].q, 0.9)
        XCTAssertEqual(parsed.filters[0].gain, 0)
    }

    func testMissingQDefaults() throws {
        let parsed = try parse("Filter 1: ON PK Fc 1000 Hz Gain 2 dB")
        XCTAssertEqual(parsed.filters[0].q, 0.7071)
    }

    func testMissingPreampIsZero() throws {
        XCTAssertEqual(try parse("Filter 1: ON PK Fc 1000 Hz Gain 2 dB Q 1").preampDb, 0)
    }

    func testJunkLinesIgnored() throws {
        let parsed = try parse(
            """
            # a comment
            hello world
            Preamp: loud
            Filter 1: ON PK Fc abc Hz Gain 2 dB Q 1
            Filter 2: ON XX Fc 100 Hz Gain 2 dB Q 1
            Filter 3: ON PK Gain 2 dB Q 1
            Filter 4: ON
            Filter 5: ON PK Fc 1000 Hz Gain 2 dB Q 1
            Filter 6: MAYBE PK Fc 1000 Hz Gain 2 dB Q 1
            """)
        XCTAssertEqual(parsed.filters.count, 1)
        XCTAssertEqual(parsed.filters[0].freq, 1000)
        XCTAssertEqual(parsed.preampDb, 0)
    }

    func testTooLargeRejected() {
        XCTAssertThrowsError(try ParametricEQParser.parse(Data(count: 65537))) {
            XCTAssertEqual($0 as? ParseError, .tooLarge)
        }
    }

    func testExactLimitAccepted() throws {
        var text = "Filter 1: ON PK Fc 1000 Hz Gain 2 dB Q 1\n"
        text += String(repeating: "#", count: 65536 - text.utf8.count)
        XCTAssertEqual(text.utf8.count, 65536)
        XCTAssertEqual(try parse(text).filters.count, 1)
    }

    func testNoFilters() {
        XCTAssertThrowsError(try parse("Preamp: -3 dB\n")) {
            XCTAssertEqual($0 as? ParseError, .noFilters)
        }
        XCTAssertThrowsError(try parse("Filter 1: OFF PK Fc 1000 Hz Gain 2 dB Q 1")) {
            XCTAssertEqual($0 as? ParseError, .noFilters)
        }
    }

    func test25FiltersRejected() {
        let text = (1...25).map { "Filter \($0): ON PK Fc \(100 + $0) Hz Gain 1 dB Q 1" }
            .joined(separator: "\n")
        XCTAssertThrowsError(try parse(text)) {
            XCTAssertEqual($0 as? ParseError, .tooManyFilters(25))
        }
    }

    func test24FiltersAccepted() throws {
        let text = (1...24).map { "Filter \($0): ON PK Fc \(100 + $0) Hz Gain 1 dB Q 1" }
            .joined(separator: "\n")
        XCTAssertEqual(try parse(text).filters.count, 24)
    }

    func testNotUTF8() {
        XCTAssertThrowsError(try ParametricEQParser.parse(Data([0xFF, 0xFE, 0xC0, 0x80]))) {
            XCTAssertEqual($0 as? ParseError, .notText)
        }
    }

    func testValuesClampedToRanges() throws {
        let parsed = try parse(
            """
            Preamp: -60 dB
            Filter 1: ON PK Fc 50000 Hz Gain 40 dB Q 50
            Filter 2: ON PK Fc 1 Hz Gain -40 dB Q 0.01
            """)
        XCTAssertEqual(parsed.preampDb, -25.5)
        XCTAssertEqual(parsed.filters[0].freq, 20000)
        XCTAssertEqual(parsed.filters[0].gain, 24)
        XCTAssertEqual(parsed.filters[0].q, 10)
        XCTAssertEqual(parsed.filters[1].freq, 20)
        XCTAssertEqual(parsed.filters[1].gain, -24)
        XCTAssertEqual(parsed.filters[1].q, 0.1)
    }

    func testUnreadableGainOrQSkipsTheLine() throws {
        let parsed = try parse(
            """
            Filter 1: ON PK Fc 105 Hz Gain -2,5 dB Q 0,70
            Filter 2: ON PK Fc 106 Hz Gain abc dB Q 1
            Filter 3: ON PK Fc 107 Hz Gain 2 dB Q 0,7
            Filter 4: ON PK Fc 108 Hz Gain
            Filter 5: ON PK Fc 109 Hz Gain 1 dB Q 1
            """)
        XCTAssertEqual(parsed.filters.map(\.freq), [109])
    }
}
