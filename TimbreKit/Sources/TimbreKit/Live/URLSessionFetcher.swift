import Foundation

/// The live `Fetching`: an ephemeral `URLSession` (no cookies, no URL cache),
/// a 15 s timeout, the `Timbre/<version>` User-Agent and no redirects. The
/// body is read as a stream and abandoned once it passes `maxBytes`.
///
/// Thin glue, untested by design: the policy around it is tested in
/// AutoEqClientTests with FakeFetcher.
public final class URLSessionFetcher: Fetching {
    public static let timeout: TimeInterval = 15

    private let session: URLSession
    private let userAgent: String

    public init(userAgent: String = URLSessionFetcher.defaultUserAgent()) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = Self.timeout
        session = URLSession(configuration: configuration)
        self.userAgent = userAgent
    }

    /// `Timbre/<CFBundleShortVersionString>`, no personal data.
    public static func defaultUserAgent(bundle: Bundle = .main) -> String {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return version.map { "Timbre/\($0)" } ?? "Timbre"
    }

    public func fetch(_ url: URL, etag: String?, maxBytes: Int) async throws -> FetchResult {
        var request = URLRequest(url: url, timeoutInterval: Self.timeout)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }

        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects())
            guard let http = response as? HTTPURLResponse else { throw FetchError.network }
            switch http.statusCode {
            case 304: return .notModified
            case 200: break
            default: throw FetchError.http(http.statusCode)
            }
            // Content-Length is the encoded size; the stream check below is the real limit.
            if http.expectedContentLength > Int64(maxBytes) { throw FetchError.tooLarge }

            var data = Data()
            data.reserveCapacity(Int(min(max(http.expectedContentLength, 0), Int64(maxBytes))))
            for try await byte in bytes {
                guard data.count < maxBytes else { throw FetchError.tooLarge }
                data.append(byte)
            }
            return .data(data, etag: http.value(forHTTPHeaderField: "ETag"))
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw FetchError.network
        }
    }
}

/// Refuses every redirect, so a request never leaves the URL it was built for;
/// the 3xx then surfaces as `FetchError.http`.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
