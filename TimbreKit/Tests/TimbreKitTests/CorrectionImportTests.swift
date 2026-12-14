import XCTest

@testable import TimbreKit

final class CorrectionImportTests: XCTestCase {
    func testErrorTextsAreTheSpecsExactWords() {
        XCTAssertEqual(CorrectionImport.message(for: .tooLarge), "This file is larger than 64 KB")
        XCTAssertEqual(CorrectionImport.message(for: .notText), "This isn't a text file")
        XCTAssertEqual(CorrectionImport.message(for: .noFilters), "No filters found")
        XCTAssertEqual(
            CorrectionImport.message(for: .tooManyFilters(31)), "31 filters is more than 24")
    }

    func testModelNameDropsTheAutoEqSuffix() {
        XCTAssertEqual(
            CorrectionImport.modelName(fromFileName: "Sennheiser HD 600 ParametricEQ.txt"),
            "Sennheiser HD 600")
        XCTAssertEqual(
            CorrectionImport.modelName(fromFileName: "AirPods Pro ParametricEQ"), "AirPods Pro")
        XCTAssertEqual(CorrectionImport.modelName(fromFileName: "my-eq.txt"), "my-eq")
        XCTAssertEqual(CorrectionImport.modelName(fromFileName: " ParametricEQ.txt"), "")
        XCTAssertEqual(CorrectionImport.modelName(fromFileName: ""), "")
    }

    func testDefaultSourceIsImported() {
        XCTAssertEqual(CorrectionImport.defaultSource, "Imported")
    }

    func testSourceAndModelAreTrimmedAndSourceFallsBack() {
        XCTAssertEqual(CorrectionImport.source("  AutoEq "), "AutoEq")
        XCTAssertEqual(CorrectionImport.source("   "), "Imported")
        XCTAssertEqual(CorrectionImport.model(" HD 600 "), "HD 600")
    }

    // MARK: - Reading files

    private func tempFile(bytes: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".txt")
        try Data(repeating: 0x41, count: bytes).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testFileOverLimitIsRejectedBySizeAlone() throws {
        let url = try tempFile(bytes: ParametricEQParser.maxBytes + 1)
        XCTAssertThrowsError(try CorrectionImport.readFile(at: url)) {
            XCTAssertEqual($0 as? ParseError, .tooLarge)
        }
    }

    func testFileAtLimitIsRead() throws {
        let url = try tempFile(bytes: ParametricEQParser.maxBytes)
        XCTAssertEqual(try CorrectionImport.readFile(at: url).count, ParametricEQParser.maxBytes)
    }

    func testMissingFileThrowsUnreadable() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID())")
        XCTAssertThrowsError(try CorrectionImport.readFile(at: url)) {
            XCTAssertEqual($0 as? CorrectionImport.ReadError, .unreadable)
        }
        XCTAssertEqual(CorrectionImport.ReadError.unreadable.message, "Couldn't read that file")
    }

    // MARK: - A picked file, read off the main thread (review M5)

    func testPickedFileIsReadInTheBackgroundAndDeliveredOnMain() throws {
        let url = try tempFile(bytes: 100)
        let executor = ManualExecutor()
        var delivered: Result<Data, Error>?

        CorrectionImport.readPicked(at: url, executor: executor) { delivered = $0 }
        XCTAssertNil(delivered, "nothing is read on the calling thread")
        XCTAssertEqual(executor.background.count, 1)
        executor.runNextBackground()
        XCTAssertNil(delivered, "the result waits for the main queue")
        executor.drainMain()

        XCTAssertEqual(try delivered?.get().count, 100)
    }

    func testPickedFileKeepsTheSizeLimit() throws {
        let url = try tempFile(bytes: ParametricEQParser.maxBytes + 1)
        let executor = ManualExecutor()
        var delivered: Result<Data, Error>?
        CorrectionImport.readPicked(at: url, executor: executor) { delivered = $0 }
        executor.runAll()
        XCTAssertThrowsError(try delivered?.get()) { XCTAssertEqual($0 as? ParseError, .tooLarge) }
    }

    func testMissingPickedFileIsUnreadable() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID())")
        let executor = ManualExecutor()
        var delivered: Result<Data, Error>?
        CorrectionImport.readPicked(at: url, executor: executor) { delivered = $0 }
        executor.runAll()
        XCTAssertThrowsError(try delivered?.get()) {
            XCTAssertEqual($0 as? CorrectionImport.ReadError, .unreadable)
        }
    }

    func testPastedTextOverLimitIsRejectedBeforeParsing() {
        let big = String(repeating: "a", count: ParametricEQParser.maxBytes + 1)
        XCTAssertThrowsError(try CorrectionImport.parse(pasted: big)) {
            XCTAssertEqual($0 as? ParseError, .tooLarge)
        }
    }

    func testParsePastedSample() throws {
        let parsed = try CorrectionImport.parse(
            pasted: "Preamp: -6.5 dB\nFilter 1: ON PK Fc 224 Hz Gain -2.8 dB Q 0.41")
        XCTAssertEqual(parsed.filters.count, 1)
        XCTAssertEqual(parsed.preampDb, -6.5)
    }

    func testStatusSeverity() {
        XCTAssertEqual(
            CorrectionImport.status(for: ParseError.noFilters), .refusal("No filters found"))
        XCTAssertEqual(
            CorrectionImport.status(for: CorrectionImport.ReadError.unreadable),
            .failure("Couldn't read that file"))
    }

    func testAfterApplyDecisions() {
        XCTAssertEqual(
            CorrectionImport.afterApply(.saved, output: "AirPods"),
            .init(clearPreview: true, note: "Saved for AirPods. See it on the EQ tab"))
        XCTAssertEqual(
            CorrectionImport.afterApply(.refused("x"), output: "AirPods"),
            .init(clearPreview: false, note: nil))
    }
}
