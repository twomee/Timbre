import Foundation

/// The live `Fetching`: an ephemeral `URLSession` (no cookies, no URL cache),
/// a 15 s idle timeout (2 min in all), the `Timbre/<version>` User-Agent and
/// no redirects. It only fetches under `AutoEqPath.base`. The body is read as
/// a stream and abandoned once it passes `maxBytes`; a body shorter than its
/// stated length is a network failure, never data.
///
/// Tested in URLSessionFetcherTests through a URLProtocol stub.
public final class URLSessionFetcher: Fetching {
    public static let timeout: TimeInterval = 15
    /// A cap on the whole transfer, so a peer dripping one byte every 14 s
    /// cannot hold a download open.
    public static let resourceTimeout: TimeInterval = 120

    private let session: URLSession
    private let userAgent: String
    private let allowedPrefix: String
    private let allowedHost: String?

    public convenience init(userAgent: String = URLSessionFetcher.defaultUserAgent()) {
        self.init(userAgent: userAgent, protocolClasses: [])
    }

    /// `protocolClasses` lets tests answer requests without a network; the
    /// session is ephemeral and cookie-free either way.
    init(userAgent: String, protocolClasses: [AnyClass], base: URL = AutoEqPath.base) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.resourceTimeout
        if !protocolClasses.isEmpty {
            configuration.protocolClasses = protocolClasses + (configuration.protocolClasses ?? [])
        }
        session = URLSession(configuration: configuration)
        self.userAgent = userAgent
        allowedPrefix = base.standardized.absoluteString
        allowedHost = base.host
    }

    /// `Timbre/<package version>` (see `PackageVersion`), no personal data.
    public static func defaultUserAgent(bundle: Bundle = .main) -> String {
        userAgent(info: bundle.infoDictionary ?? [:])
    }

    static func userAgent(info: [String: Any]) -> String {
        PackageVersion.resolve(info: info).map { "Timbre/\($0)" } ?? "Timbre"
    }

    public func fetch(_ url: URL, etag: String?, maxBytes: Int) async throws -> FetchResult {
        // Defence in depth: AutoEqPath builds every URL, but the fetcher
        // refuses anything else on its own.
        // Compared after resolving dot segments, and on the host too.
        guard url.standardized.absoluteString.hasPrefix(allowedPrefix), url.host == allowedHost
        else { throw AutoEqError.invalidPath }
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
            let stated = http.expectedContentLength
            if stated > Int64(maxBytes) { throw FetchError.tooLarge }

            var data = Data()
            data.reserveCapacity(Int(min(max(stated, 0), Int64(maxBytes))))
            for try await byte in bytes {
                guard data.count < maxBytes else { throw FetchError.tooLarge }
                data.append(byte)
            }
            // With no content coding, Content-Length is the body's own size;
            // fewer bytes means the connection was cut. (With gzip it is the
            // compressed size, so it cannot be compared.)
            let encoding = http.value(forHTTPHeaderField: "Content-Encoding")?.lowercased()
            if stated >= 0, encoding == nil || encoding == "identity", Int64(data.count) != stated {
                throw FetchError.network
            }
            return .data(data, etag: http.value(forHTTPHeaderField: "ETag"))
        } catch let error as FetchError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // URLError, or a POSIX/NSError from the stream: no usable response.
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
