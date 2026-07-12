import XCTest
@testable import Papyrus

/// F-01 dynamic URLs: `RequestBuilder.dynamicURL` replaces the endpoint
/// path at call time, resolved against `baseURL` with
/// `URL(string:relativeTo:)` — RFC 3986 browser-link semantics (the same
/// family as Retrofit's `@Url`/`HttpUrl.resolve`).
final class DynamicURLTests: XCTestCase {
    private let base = "https://api.example.com/v1/"

    private func builder(baseURL: String? = nil) -> RequestBuilder {
        RequestBuilder(baseURL: baseURL ?? base, method: "GET", path: "")
    }

    // MARK: - Resolution semantics (spec §4 table)

    func testAbsoluteURLIgnoresBase() throws {
        var req = builder()
        req.setDynamicURL("https://cdn.example.com/f.bin")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://cdn.example.com/f.bin")
    }

    func testRootedPathKeepsAuthority() throws {
        var req = builder()
        req.setDynamicURL("/health")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://api.example.com/health")
    }

    func testRelativePathResolvesAgainstBaseDirectory() throws {
        var req = builder()
        req.setDynamicURL("users/7")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://api.example.com/v1/users/7")
    }

    func testRelativePathReplacesLastSegmentWhenBaseHasNoTrailingSlash() throws {
        // RFC 3986: without a trailing slash the base's last segment is
        // replaced — the DocC-documented divergence from Retrofit, which
        // forces baseUrl to end in "/".
        var req = builder(baseURL: "https://api.example.com/v1")
        req.setDynamicURL("users/7")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://api.example.com/users/7")
    }

    func testProtocolRelativeURLKeepsScheme() throws {
        var req = builder()
        req.setDynamicURL("//cdn.example.com/f")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://cdn.example.com/f")
    }

    func testMalformedDynamicURLThrows() throws {
        var req = builder()
        req.setDynamicURL("http://[")
        XCTAssertThrowsError(try req.fullURL()) { error in
            guard let error = error as? PapyrusError else {
                return XCTFail("Expected a PapyrusError, got \(error).")
            }

            XCTAssertTrue(error.message.contains("Malformed dynamic URL"))
            XCTAssertTrue(error.message.contains("http://["))
        }
    }

    func testNonHTTPSchemeAllowed() throws {
        // Deliberately unrestricted (spec decision 2) — the HTTPService
        // decides what it can transport.
        var req = builder()
        req.setDynamicURL("ftp://files.example.com/a.bin")
        XCTAssertEqual(try req.fullURL().absoluteString, "ftp://files.example.com/a.bin")
    }

    func testURLOverloadUsesAbsoluteString() throws {
        var req = builder()
        req.setDynamicURL(URL(string: "https://cdn.example.com/f.bin")!)
        XCTAssertEqual(try req.fullURL().absoluteString, "https://cdn.example.com/f.bin")
    }

    // MARK: - Query interplay

    func testQueriesAppendedWithQuestionMark() throws {
        var req = builder()
        req.setDynamicURL("users/7")
        req.addQuery("limit", value: 50)
        XCTAssertEqual(try req.fullURL().absoluteString, "https://api.example.com/v1/users/7?limit=50")
    }

    func testQueriesAppendedWithAmpersandWhenDynamicURLHasQuery() throws {
        // The "?" vs "&" decision is made against the resolved dynamic
        // URL, not the (empty) endpoint path.
        var req = builder()
        req.setDynamicURL("page?cursor=abc")
        req.addQuery("limit", value: 50)
        XCTAssertEqual(try req.fullURL().absoluteString, "https://api.example.com/v1/page?cursor=abc&limit=50")
    }

    func testQueryValuesStillPercentEncoded() throws {
        // The dynamic URL ships as given; added queries keep the normal
        // encoding rules.
        var req = builder()
        req.setDynamicURL("search")
        req.addQuery("q", value: "a b&c")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://api.example.com/v1/search?q=a%20b%26c")
    }

    // MARK: - Exclusivity and mutation

    func testDynamicURLWithPathParametersThrows() throws {
        // The macro rejects Url + Path at compile time; the runtime guards
        // manual builder use.
        var req = builder()
        req.setDynamicURL("users/7")
        req.addParameter("id", value: "9")
        XCTAssertThrowsError(try req.fullURL()) { error in
            guard let error = error as? PapyrusError else {
                return XCTFail("Expected a PapyrusError, got \(error).")
            }

            XCTAssertTrue(error.message.contains("`id`"))
            XCTAssertTrue(error.message.contains("dynamic URL"))
        }
    }

    func testRequestModifierCanSetDynamicURL() async throws {
        // Modifiers receive the builder by inout before the URL is built,
        // so they can inject or rewrite the dynamic URL.
        let recorder = URLRecordingService()
        let provider = Provider(baseURL: base, http: recorder)
            .modifyRequests { $0.setDynamicURL("https://cdn.example.com/f.bin") }
        var req = provider.newBuilder(method: "GET", path: "ignored")
        _ = try await provider.request(&req)
        XCTAssertEqual(recorder.lastURL?.absoluteString, "https://cdn.example.com/f.bin")
    }
}

private final class URLRecordingService: HTTPService, @unchecked Sendable {
    private let lock = NSLock()
    private var _lastURL: URL?
    var lastURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return _lastURL
    }

    func build(method: String, url: URL, headers: [String: String], body: Data?) -> any PapyrusRequest {
        lock.lock()
        _lastURL = url
        lock.unlock()
        return StubRequest(url: url, method: method, headers: headers, body: body)
    }

    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        StubResponse(request: req)
    }

    func request(_ req: any PapyrusRequest, completionHandler: @escaping (any PapyrusResponse) -> Void) {
        completionHandler(StubResponse(request: req))
    }
}

private struct StubRequest: PapyrusRequest {
    var url: URL?
    var method: String
    var headers: [String: String]
    var body: Data?
}

private struct StubResponse: PapyrusResponse {
    let request: (any PapyrusRequest)?
    var body: Data? { nil }
    var headers: [String: String]? { nil }
    var statusCode: Int? { 200 }
    var error: (any Error)? { nil }

    init(request: any PapyrusRequest) {
        self.request = request
    }
}
