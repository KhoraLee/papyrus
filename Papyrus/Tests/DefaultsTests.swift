import XCTest
@testable import Papyrus

/// F-09 end-to-end: @API + @Mock + @Defaults on one protocol — the
/// generated protocol-extension wrappers serve both, omitted optionals stay
/// out of the request (A9/query-skip), and @Default custom values are sent.
final class DefaultsTests: XCTestCase {

    func testDefaultOmittedCallReachesMock() async throws {
        let mock = TelegramLikeMock()
        mock.mockUpdates { offset, limit in
            "offset=\(offset.map(String.init) ?? "nil") limit=\(limit)"
        }

        // Both parameters omitted: offset defaults to nil, limit to 20.
        let result = try await mock.updates()
        XCTAssertEqual(result, "offset=nil limit=20")

        // Partial override still flows through the same wrapper.
        let overridden = try await mock.updates(offset: 5)
        XCTAssertEqual(overridden, "offset=5 limit=20")
    }

    func testDefaultsShapeTheRealRequest() async throws {
        let recorder = URLRecordingService()
        let provider = Provider(baseURL: "https://example.com", http: recorder)
        let api = TelegramLikeAPI(provider: provider)

        _ = try? await api.updates()
        let url = try XCTUnwrap(recorder.lastURL?.absoluteString)
        // The omitted optional never reaches the URL; the custom default does.
        XCTAssertEqual(url, "https://example.com/updates?limit=20")
    }
}

@API
@Mock
@Defaults
protocol TelegramLike {
    @Default(["limit": 20])
    @GET("/updates")
    func updates(offset: Query<Int?>, limit: Query<Int>) async throws -> String
}

private final class URLRecordingService: HTTPService, @unchecked Sendable {
    private let lock = NSLock()
    private var _lastURL: URL?
    var lastURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return _lastURL
    }

    private func record(_ url: URL?) {
        lock.lock()
        _lastURL = url
        lock.unlock()
    }

    func build(method: String, url: URL, headers: [String: String], body: Data?) -> any PapyrusRequest {
        record(url)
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
    var body: Data? { Data("\"ok\"".utf8) }
    var headers: [String: String]? { nil }
    var statusCode: Int? { 200 }
    var error: (any Error)? { nil }
}
