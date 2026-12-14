import XCTest

@testable import TimbreKit

/// Answers every request of a stubbed session from a script, without a network,
/// and records the requests it saw.
final class StubURLProtocol: URLProtocol {
    enum Step {
        case response(Int, [String: String])
        case redirect(to: URL)
        case body(Data)
        case fail(URLError.Code)
        case finish
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var script: [Step] = []
    nonisolated(unsafe) private static var seen: [URLRequest] = []

    static func set(_ steps: [Step]) {
        lock.withLock {
            script = steps
            seen = []
        }
    }

    static var requests: [URLRequest] { lock.withLock { seen } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let steps = Self.lock.withLock {
            Self.seen.append(request)
            return Self.script
        }
        guard let client, let url = request.url else { return }
        for step in steps {
            switch step {
            case .response(let status, let headers):
                let response = HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
                client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            case .redirect(let target):
                let response = HTTPURLResponse(
                    url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                    headerFields: ["Location": target.absoluteString])!
                client.urlProtocol(
                    self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
                client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            case .body(let data):
                client.urlProtocol(self, didLoad: data)
            case .fail(let code):
                client.urlProtocol(self, didFailWithError: URLError(code))
                return
            case .finish:
                client.urlProtocolDidFinishLoading(self)
            }
        }
    }

    override func stopLoading() {}
}

final class URLSessionFetcherTests: XCTestCase {
    private let url = AutoEqPath.indexURL(base: AutoEqPath.base)
    private let fetcher = URLSessionFetcher(
        userAgent: "Timbre/9.9", protocolClasses: [StubURLProtocol.self])

    private func fetch(maxBytes: Int = 16, etag: String? = nil) async -> Result<FetchResult, Error>
    {
        do {
            return .success(try await fetcher.fetch(url, etag: etag, maxBytes: maxBytes))
        } catch {
            return .failure(error)
        }
    }

    private func error(_ result: Result<FetchResult, Error>) -> FetchError? {
        if case .failure(let error) = result { return error as? FetchError }
        return nil
    }

    func testReturnsBodyAndETagAndSendsHeaders() async {
        StubURLProtocol.set([
            .response(200, ["ETag": "\"e1\"", "Content-Length": "5"]), .body(Data("hello".utf8)),
            .finish,
        ])
        let result = await fetch(etag: "\"e0\"")
        XCTAssertEqual(try? result.get(), .data(Data("hello".utf8), etag: "\"e1\""))
        let request = StubURLProtocol.requests.first
        XCTAssertEqual(request?.value(forHTTPHeaderField: "User-Agent"), "Timbre/9.9")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "If-None-Match"), "\"e0\"")
        XCTAssertNil(request?.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(request?.timeoutInterval, 15)
    }

    func testNotModified() async {
        StubURLProtocol.set([.response(304, [:]), .finish])
        let r8 = await fetch()

        XCTAssertEqual(try? r8.get(), .notModified)
    }

    func testOtherStatusIsHTTPError() async {
        StubURLProtocol.set([.response(503, [:]), .body(Data("down".utf8)), .finish])
        let r1 = await fetch()

        XCTAssertEqual(error(r1), .http(503))
    }

    func testRefusesRedirects() async {
        let elsewhere = URL(string: "https://example.com/elsewhere")!
        StubURLProtocol.set([.redirect(to: elsewhere), .finish])
        let r2 = await fetch()

        XCTAssertEqual(error(r2), .http(302))
        XCTAssertEqual(StubURLProtocol.requests.map(\.url), [url], "the target is never requested")
    }

    func testStreamedBodyStopsPastMaxBytes() async {
        // No Content-Length: only the stream check can catch it.
        StubURLProtocol.set([.response(200, [:]), .body(Data(count: 17)), .finish])
        let r3 = await fetch(maxBytes: 16)

        XCTAssertEqual(error(r3), .tooLarge)

        StubURLProtocol.set([.response(200, [:]), .body(Data(count: 16)), .finish])
        let r9 = await fetch(maxBytes: 16)

        XCTAssertEqual(try? r9.get(), .data(Data(count: 16), etag: nil))
    }

    func testStatedLengthOverMaxBytesIsRejectedEarly() async {
        StubURLProtocol.set([.response(200, ["Content-Length": "17"]), .finish])
        let r4 = await fetch(maxBytes: 16)

        XCTAssertEqual(error(r4), .tooLarge)
    }

    func testTruncatedBodyIsANetworkFailure() async {
        // Fewer bytes than stated, then a clean end.
        StubURLProtocol.set([
            .response(200, ["Content-Length": "10"]), .body(Data("short".utf8)), .finish,
        ])
        let r5 = await fetch()

        XCTAssertEqual(error(r5), .network)
        // The connection drops mid-body.
        StubURLProtocol.set([
            .response(200, ["Content-Length": "10"]), .body(Data("short".utf8)),
            .fail(.networkConnectionLost),
        ])
        let r6 = await fetch()

        XCTAssertEqual(error(r6), .network)
        // A gzip body's Content-Length is the compressed size: not compared.
        StubURLProtocol.set([
            .response(200, ["Content-Length": "3", "Content-Encoding": "gzip"]),
            .body(Data("hello".utf8)), .finish,
        ])
        let r10 = await fetch()

        XCTAssertEqual(try? r10.get(), .data(Data("hello".utf8), etag: nil))
    }

    func testOfflineIsANetworkFailure() async {
        StubURLProtocol.set([.fail(.notConnectedToInternet)])
        let r7 = await fetch()

        XCTAssertEqual(error(r7), .network)
    }

    func testRefusesURLsOutsideTheBase() async {
        StubURLProtocol.set([.response(200, [:]), .finish])
        do {
            _ = try await fetcher.fetch(
                URL(string: "https://example.com/results/INDEX.md")!, etag: nil, maxBytes: 16)
            XCTFail("fetched outside the base")
        } catch {
            XCTAssertEqual(error as? AutoEqError, .invalidPath)
        }
        XCTAssertEqual(StubURLProtocol.requests, [])
    }

    func testRefusesDotSegmentsAndOtherHostsBehindTheBasePrefix() async {
        StubURLProtocol.set([.response(200, [:]), .finish])
        let base = AutoEqPath.base.absoluteString
        for raw in [
            base + "../x", base + "a/../../../x",
            base.replacingOccurrences(of: "https://", with: "http://"),
        ] {
            do {
                _ = try await fetcher.fetch(URL(string: raw)!, etag: nil, maxBytes: 16)
                XCTFail("fetched \(raw)")
            } catch {
                XCTAssertEqual(error as? AutoEqError, .invalidPath, raw)
            }
        }
        XCTAssertEqual(StubURLProtocol.requests, [])
    }

    func testDefaultUserAgentHasNoPersonalData() {
        XCTAssertTrue(URLSessionFetcher.defaultUserAgent().hasPrefix("Timbre"))
        XCTAssertEqual(URLSessionFetcher.defaultUserAgent(bundle: Bundle(for: Self.self)), "Timbre")
    }
}
