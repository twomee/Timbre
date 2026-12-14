import XCTest

@testable import TimbreKit

final class FileIndexCacheTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileIndexCacheTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRoundTripsDataETagAndDate() {
        let cache = FileIndexCache(directory: directory)
        XCTAssertNil(cache.load())
        let date = Date(timeIntervalSince1970: 1_800_000_000.5)
        cache.save(Data("index\nbody".utf8), etag: "W/\"abc\"", at: date)
        let loaded = FileIndexCache(directory: directory).load()
        XCTAssertEqual(loaded?.data, Data("index\nbody".utf8))
        XCTAssertEqual(loaded?.etag, "W/\"abc\"")
        XCTAssertEqual(loaded?.fetchedAt, date)

        cache.save(Data(), etag: nil, at: date)
        XCTAssertEqual(cache.load()?.data, Data())
        XCTAssertNil(cache.load()?.etag)
    }

    func testCorruptFileLoadsAsNothing() throws {
        let cache = FileIndexCache(directory: directory)
        cache.save(Data("x".utf8), etag: nil, at: Date())
        let file = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .first)
        try Data("not a cache".utf8).write(to: file)
        XCTAssertNil(cache.load())
    }

    func testDefaultDirectoryIsInCaches() throws {
        let caches = try XCTUnwrap(
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        let url = try XCTUnwrap(FileIndexCache.defaultDirectory())
        XCTAssertEqual(
            url.standardizedFileURL,
            caches.appendingPathComponent(
                "com.timbreeq.app/autoeq", isDirectory: true
            ).standardizedFileURL)
    }
}
