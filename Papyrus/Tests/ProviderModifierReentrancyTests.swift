import HTTPTypes
import XCTest
@testable import Papyrus

/// Regression tests for the request-modifier pipeline's locking behavior:
/// user `modify` code must run outside `Provider`'s modifier lock so that a
/// modifier may safely call back into the provider (e.g. register another
/// modifier), and concurrent registration/request-building must be safe.
final class ProviderModifierReentrancyTests: XCTestCase {

    /// A modifier that registers another modifier from inside `modify` used
    /// to deadlock permanently: `createRequest` invoked user code while
    /// holding the (non-recursive) `NSLock` guarding the modifiers array,
    /// and `modifyRequests` then tried to take that same lock.
    func testReentrantModifierRegistrationDoesNotDeadlock() async throws {
        let service = RecordingHTTPService()
        let provider = Provider(baseURL: "https://example.com", http: service)
        let once = OnceFlag()
        provider.modifyRequests { req in
            try req.addHeader("X-Outer", value: "yes")
            if once.tryConsume() {
                // Re-entrant registration: this used to deadlock.
                provider.modifyRequests { req in
                    try req.addHeader("X-Reentrant", value: "yes")
                }
            }
        }

        var first = provider.newBuilder(method: "GET", path: "one")
        _ = try await provider.request(&first)

        // Snapshot semantics: a modifier registered while modifiers are
        // running takes effect starting with the NEXT request (same as
        // interceptors).
        let firstBuilt = try XCTUnwrap(service.builtRequests.first)
        XCTAssertEqual(firstBuilt.headers[.xOuter], "yes")
        XCTAssertNil(firstBuilt.headers[.xReentrant])

        var second = provider.newBuilder(method: "GET", path: "two")
        _ = try await provider.request(&second)

        XCTAssertEqual(service.builtRequests.count, 2)
        let secondBuilt = try XCTUnwrap(service.builtRequests.last)
        XCTAssertEqual(secondBuilt.headers[.xOuter], "yes")
        XCTAssertEqual(secondBuilt.headers[.xReentrant], "yes")
    }

    /// Building requests while other tasks register modifiers must neither
    /// crash nor corrupt the modifiers array.
    func testConcurrentRequestBuildingWhileAddingModifiers() async throws {
        let service = RecordingHTTPService()
        let provider = Provider(baseURL: "https://example.com", http: service)
        let iterations = 50

        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<iterations {
                group.addTask {
                    var builder = provider.newBuilder(method: "GET", path: "path\(i)")
                    _ = try await provider.request(&builder)
                }
                group.addTask {
                    _ = provider.modifyRequests { req in
                        try req.addHeader("X-Modifier-\(i)", value: "\(i)")
                    }
                }
            }
            try await group.waitForAll()
        }

        XCTAssertEqual(service.builtRequests.count, iterations)
        XCTAssertEqual(service.sentRequests.count, iterations)
    }
}

// MARK: - Test doubles

/// Returns `true` exactly once, thread-safely.
private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var consumed = false

    func tryConsume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !consumed else { return false }
        consumed = true
        return true
    }
}

private struct FakeRequest: PapyrusRequest {
    var url: URL?
    var method: String
    var headers: HTTPFields
    var body: Data?
}

private struct FakeResponse: PapyrusResponse {
    var request: (any PapyrusRequest)? = nil
    var body: Data? = nil
    var headers: HTTPFields? = nil
    var statusCode: Int? = 200
    var error: (any Error)? = nil
}

/// Fake `HTTPService` that records built and sent requests.
private final class RecordingHTTPService: HTTPService, @unchecked Sendable {
    private let lock = NSLock()
    private var _builtRequests: [any PapyrusRequest] = []
    private var _sentRequests: [any PapyrusRequest] = []

    var builtRequests: [any PapyrusRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _builtRequests
    }

    var sentRequests: [any PapyrusRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _sentRequests
    }

    func build(method: String, url: URL, headers: HTTPFields, body: Data?) -> any PapyrusRequest {
        let request = FakeRequest(url: url, method: method, headers: headers, body: body)
        lock.lock()
        _builtRequests.append(request)
        lock.unlock()
        return request
    }

    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        lock.lock()
        _sentRequests.append(req)
        lock.unlock()
        return FakeResponse(request: req)
    }
}

extension HTTPField.Name {
    fileprivate static let xOuter = HTTPField.Name("X-Outer")!
    fileprivate static let xReentrant = HTTPField.Name("X-Reentrant")!
}
