import XCTest
@testable import Papyrus

/// F-07 timeouts: `RequestBuilder.timeout` → `PapyrusRequest.timeout`
/// (protocol requirement, so the existential assignment in
/// `Provider.createRequest` dispatches to the conformer's witness).
final class TimeoutTests: XCTestCase {

    func testBuilderTimeoutReachesURLRequestTimeoutInterval() async throws {
        // URLSession is the HTTPService, so the built request is a real
        // URLRequest — the dynamic-dispatch path the 07-08 verification
        // proved (an extension-only member would bind to the no-op and
        // leave 60 here).
        let recorder = RequestRecordingService()
        let provider = Provider(baseURL: "https://example.com", http: recorder)
        var req = provider.newBuilder(method: "GET", path: "big")
        req.timeout = 42
        _ = try await provider.request(&req)

        guard let urlRequest = recorder.lastRequest as? URLRequest else {
            return XCTFail("Expected a URLRequest, got \(String(describing: recorder.lastRequest))")
        }

        XCTAssertEqual(urlRequest.timeoutInterval, 42)
    }

    func testNilTimeoutKeepsTransportDefault() async throws {
        let recorder = RequestRecordingService()
        let provider = Provider(baseURL: "https://example.com", http: recorder)
        var req = provider.newBuilder(method: "GET", path: "ping")
        _ = try await provider.request(&req)

        guard let urlRequest = recorder.lastRequest as? URLRequest else {
            return XCTFail("Expected a URLRequest, got \(String(describing: recorder.lastRequest))")
        }

        // URLRequest's own default stays untouched.
        XCTAssertEqual(urlRequest.timeoutInterval, 60)
    }

    func testURLRequestTimeoutBridging() {
        var request = URLRequest(url: URL(string: "https://example.com")!)
        // The getter surfaces timeoutInterval as-is — including the
        // 60-second default ("unset" is indistinguishable from "set to 60").
        XCTAssertEqual(request.timeout, 60)

        request.timeout = 5
        XCTAssertEqual(request.timeoutInterval, 5)

        // nil assignment is a no-op, not a reset (F-07 decision 1).
        request.timeout = nil
        XCTAssertEqual(request.timeoutInterval, 5)
    }

    func testCustomRequestWithoutTimeoutSilentlyIgnores() async throws {
        // A conformer that predates `timeout` gets the default no-op
        // witness: nothing crashes, the getter stays nil.
        let recorder = MinimalRequestService()
        let provider = Provider(baseURL: "https://example.com", http: recorder)
        var req = provider.newBuilder(method: "GET", path: "x")
        req.timeout = 42
        _ = try await provider.request(&req)

        XCTAssertNotNil(recorder.lastRequest)
        XCTAssertNil(recorder.lastRequest?.timeout)
    }
}

/// Builds real `URLRequest`s (like `URLSession`) but never hits the network.
private final class RequestRecordingService: HTTPService, @unchecked Sendable {
    private let lock = NSLock()
    private var _lastRequest: (any PapyrusRequest)?
    var lastRequest: (any PapyrusRequest)? {
        lock.lock()
        defer { lock.unlock() }
        return _lastRequest
    }

    func build(method: String, url: URL, headers: [String: String], body: Data?) -> any PapyrusRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.allHTTPHeaderFields = headers
        return request
    }

    private func record(_ req: any PapyrusRequest) {
        lock.lock()
        _lastRequest = req
        lock.unlock()
    }

    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        record(req)
        return OKResponse(request: req)
    }

    func request(_ req: any PapyrusRequest, completionHandler: @escaping (any PapyrusResponse) -> Void) {
        completionHandler(OKResponse(request: req))
    }
}

/// A request type that does NOT implement `timeout` — exercises the
/// default no-op witness.
private struct MinimalRequest: PapyrusRequest {
    var url: URL?
    var method: String
    var headers: [String: String]
    var body: Data?
}

private final class MinimalRequestService: HTTPService, @unchecked Sendable {
    private let lock = NSLock()
    private var _lastRequest: (any PapyrusRequest)?
    var lastRequest: (any PapyrusRequest)? {
        lock.lock()
        defer { lock.unlock() }
        return _lastRequest
    }

    func build(method: String, url: URL, headers: [String: String], body: Data?) -> any PapyrusRequest {
        MinimalRequest(url: url, method: method, headers: headers, body: body)
    }

    private func record(_ req: any PapyrusRequest) {
        lock.lock()
        _lastRequest = req
        lock.unlock()
    }

    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        record(req)
        return OKResponse(request: req)
    }

    func request(_ req: any PapyrusRequest, completionHandler: @escaping (any PapyrusResponse) -> Void) {
        completionHandler(OKResponse(request: req))
    }
}

private struct OKResponse: PapyrusResponse {
    let request: (any PapyrusRequest)?
    var body: Data? { nil }
    var headers: [String: String]? { nil }
    var statusCode: Int? { 200 }
    var error: (any Error)? { nil }

    init(request: any PapyrusRequest) {
        self.request = request
    }
}
