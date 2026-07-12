import XCTest
@testable import Papyrus

/// F-08: `EndpointInfo` on the builder, bound to
/// `PapyrusContext.endpoint` around the interceptor chain and service.
final class EndpointMetadataTests: XCTestCase {

    private let todosEndpoint = EndpointInfo(
        apiName: "Todos", functionName: "todos", method: "GET", pathTemplate: "/todos/:id"
    )

    func testEndpointVisibleInInterceptorAndService() async throws {
        let capture = EndpointCapture()
        let service = CapturingService(capture: capture)
        let provider = Provider(baseURL: "https://example.com", http: service)
            .intercept { req, next in
                capture.interceptorSaw(PapyrusContext.endpoint)
                return try await next(req)
            }

        var req = provider.newBuilder(method: "GET", path: "/todos/:id")
        req.addParameter("id", value: "1")
        req.endpoint = todosEndpoint
        _ = try await provider.request(&req)

        XCTAssertEqual(capture.interceptorEndpoints, [todosEndpoint])
        XCTAssertEqual(capture.serviceEndpoints, [todosEndpoint])
    }

    func testManualBuilderLeavesEndpointNil() async throws {
        let capture = EndpointCapture()
        let service = CapturingService(capture: capture)
        let provider = Provider(baseURL: "https://example.com", http: service)
            .intercept { req, next in
                capture.interceptorSaw(PapyrusContext.endpoint)
                return try await next(req)
            }

        var req = provider.newBuilder(method: "GET", path: "x")
        _ = try await provider.request(&req)

        XCTAssertEqual(capture.interceptorEndpoints, [nil])
    }

    func testConcurrentRequestsObserveTheirOwnEndpoint() async throws {
        // TaskLocal values are task-isolated: two concurrent requests must
        // never observe each other's metadata.
        let capture = EndpointCapture()
        let service = CapturingService(capture: capture)
        let matches = MatchCounter()
        let provider = Provider(baseURL: "https://example.com", http: service)
            .intercept { req, next in
                if PapyrusContext.endpoint?.functionName == req.url?.lastPathComponent {
                    matches.increment()
                }
                return try await next(req)
            }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for name in ["alpha", "beta", "gamma", "delta"] {
                group.addTask {
                    var req = provider.newBuilder(method: "GET", path: name)
                    req.endpoint = EndpointInfo(apiName: "A", functionName: name, method: "GET", pathTemplate: name)
                    _ = try await provider.request(&req)
                }
            }
            try await group.waitForAll()
        }

        XCTAssertEqual(matches.count, 4)
    }

    func testEndpointNilOutsideRequestScope() async throws {
        let service = CapturingService(capture: EndpointCapture())
        let provider = Provider(baseURL: "https://example.com", http: service)
        var req = provider.newBuilder(method: "GET", path: "x")
        req.endpoint = todosEndpoint
        _ = try await provider.request(&req)

        XCTAssertNil(PapyrusContext.endpoint)
    }
}

// MARK: - Fakes

private final class EndpointCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var _interceptor: [EndpointInfo?] = []
    private var _service: [EndpointInfo?] = []

    var interceptorEndpoints: [EndpointInfo?] {
        lock.lock()
        defer { lock.unlock() }
        return _interceptor
    }

    var serviceEndpoints: [EndpointInfo?] {
        lock.lock()
        defer { lock.unlock() }
        return _service
    }

    func interceptorSaw(_ endpoint: EndpointInfo?) {
        lock.lock()
        _interceptor.append(endpoint)
        lock.unlock()
    }

    func serviceSaw(_ endpoint: EndpointInfo?) {
        lock.lock()
        _service.append(endpoint)
        lock.unlock()
    }
}

private final class MatchCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return _count
    }

    func increment() {
        lock.lock()
        _count += 1
        lock.unlock()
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
}

private final class CapturingService: HTTPService, @unchecked Sendable {
    let capture: EndpointCapture

    init(capture: EndpointCapture) {
        self.capture = capture
    }

    func build(method: String, url: URL, headers: [String: String], body: Data?) -> any PapyrusRequest {
        StubRequest(url: url, method: method, headers: headers, body: body)
    }

    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        capture.serviceSaw(PapyrusContext.endpoint)
        return StubResponse(request: req)
    }

    func request(_ req: any PapyrusRequest, completionHandler: @escaping (any PapyrusResponse) -> Void) {
        completionHandler(StubResponse(request: req))
    }
}
