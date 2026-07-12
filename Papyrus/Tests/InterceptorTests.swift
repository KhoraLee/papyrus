import HTTPTypes
import XCTest
@testable import Papyrus

/// Characterization tests pinning the CURRENT behavior of `Provider`'s
/// interceptor / request-modifier pipeline (and the built-in `CurlLogger`
/// interceptor) ahead of the planned concurrency refactor. These tests
/// describe what the code does today, not necessarily what it should do.
final class InterceptorTests: XCTestCase {

    // MARK: Interceptor ordering

    func testInterceptorsRunInOrderAddedOutermostFirst() async throws {
        let log = EventLog()
        let service = RecordingHTTPService(log: log)
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.add(interceptor: LoggingInterceptor(name: "A", log: log))
        provider.add(interceptor: LoggingInterceptor(name: "B", log: log))

        var builder = provider.newBuilder(method: "GET", path: "foo")
        let response = try await provider.request(&builder)

        // First-added interceptor is outermost: chain is built by folding the
        // interceptor array in reverse over the raw HTTPService call.
        XCTAssertEqual(log.events, [
            "A:before:GET",
            "B:before:GET",
            "service:GET",
            "B:after:200",
            "A:after:200",
        ])
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(service.sentRequests.count, 1)
        XCTAssertEqual(service.sentRequests.first?.url?.absoluteString, "https://example.com/foo")
    }

    func testInitInterceptorsRunBeforeAddedInterceptors() async throws {
        let log = EventLog()
        let service = RecordingHTTPService(log: log)
        let provider = Provider(
            baseURL: "https://example.com",
            http: service,
            interceptors: [LoggingInterceptor(name: "Init", log: log)]
        )
        provider.add(interceptor: LoggingInterceptor(name: "Added", log: log))

        var builder = provider.newBuilder(method: "GET", path: "foo")
        _ = try await provider.request(&builder)

        XCTAssertEqual(log.events, [
            "Init:before:GET",
            "Added:before:GET",
            "service:GET",
            "Added:after:200",
            "Init:after:200",
        ])
    }

    func testInsertInterceptorAtIndexZeroRunsOutermost() async throws {
        let log = EventLog()
        let service = RecordingHTTPService(log: log)
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.add(interceptor: LoggingInterceptor(name: "B", log: log))
        provider.insert(interceptor: LoggingInterceptor(name: "A", log: log), at: 0)

        var builder = provider.newBuilder(method: "GET", path: "foo")
        _ = try await provider.request(&builder)

        XCTAssertEqual(log.events, [
            "A:before:GET",
            "B:before:GET",
            "service:GET",
            "B:after:200",
            "A:after:200",
        ])
    }

    func testInterceptClosureAppendsToChainAndReturnsSelf() async throws {
        let log = EventLog()
        let service = RecordingHTTPService(log: log)
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.add(interceptor: LoggingInterceptor(name: "A", log: log))
        let returned = provider.intercept { req, next in
            log.record("closure:before:\(req.method)")
            let res = try await next(req)
            log.record("closure:after:\(res.statusCode.map(String.init) ?? "nil")")
            return res
        }

        // `intercept(action:)` is chainable; it returns the same provider.
        XCTAssertIdentical(returned, provider)

        var builder = provider.newBuilder(method: "GET", path: "foo")
        _ = try await provider.request(&builder)

        // The closure API appends, so it runs inside previously added interceptors.
        XCTAssertEqual(log.events, [
            "A:before:GET",
            "closure:before:GET",
            "service:GET",
            "closure:after:200",
            "A:after:200",
        ])
    }

    // MARK: Short-circuiting and error propagation

    func testInterceptorCanShortCircuitWithoutCallingNext() async throws {
        let log = EventLog()
        let service = RecordingHTTPService(log: log)
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.add(interceptor: ShortCircuitInterceptor(log: log, response: FakeResponse(statusCode: 299)))
        provider.add(interceptor: LoggingInterceptor(name: "Inner", log: log))

        var builder = provider.newBuilder(method: "GET", path: "foo")
        let response = try await provider.request(&builder)

        // Inner interceptor and the HTTP service never run.
        XCTAssertEqual(log.events, ["short-circuit:GET"])
        XCTAssertEqual(response.statusCode, 299)
        XCTAssertTrue(service.sentRequests.isEmpty)
        // NOTE: current behavior — the request is still fully built (modifiers,
        // URL, body) before the chain runs, even if an interceptor short-circuits.
        XCTAssertEqual(service.builtRequests.count, 1)
    }

    func testInterceptorThrownErrorPropagatesThroughOuterInterceptors() async throws {
        let log = EventLog()
        let service = RecordingHTTPService(log: log)
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.add(interceptor: RethrowingInterceptor(log: log))
        provider.add(interceptor: ThrowingInterceptor(log: log))

        var builder = provider.newBuilder(method: "GET", path: "foo")
        do {
            _ = try await provider.request(&builder)
            XCTFail("Expected provider.request to rethrow the interceptor's error")
        } catch let error as TestChainError {
            XCTAssertEqual(error, .boom)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }

        // The outer interceptor observed (and rethrew) the inner throw; the
        // service was never reached.
        XCTAssertEqual(log.events, ["throwing:GET", "outer:caught"])
        XCTAssertTrue(service.sentRequests.isEmpty)
    }

    func testInterceptorCanReplaceResponse() async throws {
        let log = EventLog()
        let service = RecordingHTTPService(log: log)
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.intercept { req, next in
            _ = try await next(req)
            return FakeResponse(statusCode: 599)
        }

        var builder = provider.newBuilder(method: "GET", path: "foo")
        let response = try await provider.request(&builder)

        // The interceptor's response wins; the service was still called.
        XCTAssertEqual(response.statusCode, 599)
        XCTAssertEqual(service.sentRequests.count, 1)
    }

    // MARK: Request modifiers

    func testModifiersApplyInRegistrationOrder() async throws {
        let service = RecordingHTTPService()
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.modifyRequests { req in
            try req.addHeader("X-Trace", value: "first")
        }
        let returned = provider.modifyRequests { req in
            let existing = req.headers[.xTrace] ?? ""
            try req.addHeader("X-Trace", value: existing + "+second")
        }

        // `modifyRequests(action:)` is chainable; it returns the same provider.
        XCTAssertIdentical(returned, provider)

        var builder = provider.newBuilder(method: "GET", path: "foo")
        _ = try await provider.request(&builder)

        let built = try XCTUnwrap(service.builtRequests.first)
        // Second modifier saw the first modifier's change: registration order.
        XCTAssertEqual(built.headers[.xTrace], "first+second")
        // Requests without a body carry no content headers.
        XCTAssertNil(built.headers[.contentType])
        XCTAssertNil(built.headers[.contentLength])
    }

    func testInitModifiersRunBeforeAddedModifiers() async throws {
        let service = RecordingHTTPService()
        let provider = Provider(
            baseURL: "https://example.com",
            http: service,
            modifiers: [AppendingHeaderModifier(tag: "init")]
        )
        provider.modifyRequests { req in
            let existing = req.headers[.xTrace] ?? ""
            try req.addHeader("X-Trace", value: existing + "+added")
        }

        var builder = provider.newBuilder(method: "GET", path: "foo")
        _ = try await provider.request(&builder)

        let built = try XCTUnwrap(service.builtRequests.first)
        XCTAssertEqual(built.headers[.xTrace], "init+added")
    }

    func testModifierCanRewriteMethodAndPath() async throws {
        let service = RecordingHTTPService()
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.modifyRequests { req in
            req.method = "POST"
            req.path = "rewritten"
        }

        var builder = provider.newBuilder(method: "GET", path: "original")
        _ = try await provider.request(&builder)

        let built = try XCTUnwrap(service.builtRequests.first)
        // Modifiers run in createRequest before the URL is composed, so their
        // changes are visible in the built request.
        XCTAssertEqual(built.method, "POST")
        XCTAssertEqual(built.url?.absoluteString, "https://example.com/rewritten")
    }

    func testModifierErrorPropagatesAndRequestIsNotSent() async throws {
        let log = EventLog()
        let service = RecordingHTTPService(log: log)
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.add(interceptor: LoggingInterceptor(name: "A", log: log))
        provider.modifyRequests { _ in
            throw TestChainError.boom
        }

        var builder = provider.newBuilder(method: "GET", path: "foo")
        do {
            _ = try await provider.request(&builder)
            XCTFail("Expected the modifier's error to propagate")
        } catch let error as TestChainError {
            XCTAssertEqual(error, .boom)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }

        // Modifier failures abort before the interceptor chain and the service.
        XCTAssertEqual(log.events, [])
        XCTAssertTrue(service.builtRequests.isEmpty)
        XCTAssertTrue(service.sentRequests.isEmpty)
    }

    // MARK: Built-in interceptor: CurlLogger

    func testCurlLoggerAlwaysLogsBeforeForwarding() async throws {
        let log = EventLog()
        let service = RecordingHTTPService(log: log)
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.add(interceptor: CurlLogger(when: .always) { log.record("curl:\($0)") })

        var builder = provider.newBuilder(method: "GET", path: "foo")
        let response = try await provider.request(&builder)

        XCTAssertEqual(log.events.count, 2)
        let curlEvent = try XCTUnwrap(log.events.first)
        // Logged before the request is forwarded down the chain.
        XCTAssertEqual(log.events.last, "service:GET")
        XCTAssertTrue(curlEvent.hasPrefix("curl:curl 'https://example.com/foo'"))
        XCTAssertTrue(curlEvent.contains("-X GET"))
        // Passes the response through untouched.
        XCTAssertEqual(response.statusCode, 200)
    }

    func testCurlLoggerOnErrorLogsWhenNextThrows() async throws {
        // Success path: nothing is logged.
        let successLog = EventLog()
        let successService = RecordingHTTPService()
        let successProvider = Provider(baseURL: "https://example.com", http: successService)
        successProvider.add(interceptor: CurlLogger(when: .onError) { successLog.record("curl:\($0)") })
        var successBuilder = successProvider.newBuilder(method: "GET", path: "foo")
        _ = try await successProvider.request(&successBuilder)
        XCTAssertEqual(successLog.events, [])

        // Throwing path: the request is logged and the error is rethrown.
        let log = EventLog()
        let service = RecordingHTTPService()
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.add(interceptor: CurlLogger(when: .onError) { log.record("curl:\($0)") })
        provider.add(interceptor: ThrowingInterceptor(log: log))

        var builder = provider.newBuilder(method: "GET", path: "foo")
        do {
            _ = try await provider.request(&builder)
            XCTFail("Expected CurlLogger to rethrow the inner error")
        } catch let error as TestChainError {
            XCTAssertEqual(error, .boom)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }

        XCTAssertEqual(log.events.count, 2)
        XCTAssertEqual(log.events.first, "throwing:GET")
        XCTAssertTrue(try XCTUnwrap(log.events.last).hasPrefix("curl:curl 'https://example.com/foo'"))
    }

    func testCurlLoggerOnErrorLogsWhenResponseCarriesError() async throws {
        // m17 (fixed 2026-07-12): HTTPService.request never throws; transport
        // failures are surfaced via `response.error` (see URLSession+Papyrus).
        // `.onError` now fires for error-carrying responses too — previously
        // it only caught thrown errors and was dead code with the standard
        // transport.
        let log = EventLog()
        let service = RecordingHTTPService(scriptedError: TestChainError.boom)
        let provider = Provider(baseURL: "https://example.com", http: service)
        provider.add(interceptor: CurlLogger(when: .onError) { log.record("curl:\($0)") })

        var builder = provider.newBuilder(method: "GET", path: "foo")
        let response = try await provider.request(&builder)

        XCTAssertNotNil(response.error)
        XCTAssertEqual(log.events.count, 1)
        XCTAssertTrue(try XCTUnwrap(log.events.first).hasPrefix("curl:curl 'https://example.com/foo'"))
    }

    func testCurlCommandFormat() {
        let request = FakeRequest(
            url: URL(string: "https://example.com/x"),
            method: "POST",
            headers: [HTTPField.Name("B-Header")!: "2", HTTPField.Name("A-Header")!: "1"],
            body: Data("hi".utf8)
        )

        XCTAssertEqual(request.curl(sortedHeaders: true), """
        curl 'https://example.com/x' \\
        -X POST \\
        -H 'A-Header: 1' \\
        -H 'B-Header: 2' \\
        -d 'hi'
        """)

        // Without a URL, the command starts with a bare `curl`.
        let urllessRequest = FakeRequest(url: nil, method: "GET", headers: [:], body: nil)
        XCTAssertEqual(urllessRequest.curl(), "curl \\\n-X GET")
    }
}

// MARK: - Test doubles

private enum TestChainError: Error, Equatable {
    case boom
}

/// A thread-safe, append-only event log for asserting execution order.
private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [String] = []

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _events
    }

    func record(_ event: String) {
        lock.lock()
        defer { lock.unlock() }
        _events.append(event)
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

/// Fake `HTTPService` that records built and sent requests and returns a
/// scripted response.
private final class RecordingHTTPService: HTTPService, @unchecked Sendable {
    private let lock = NSLock()
    private var _builtRequests: [any PapyrusRequest] = []
    private var _sentRequests: [any PapyrusRequest] = []
    private let log: EventLog?
    private let scriptedStatusCode: Int
    private let scriptedError: (any Error)?

    init(log: EventLog? = nil, scriptedStatusCode: Int = 200, scriptedError: (any Error)? = nil) {
        self.log = log
        self.scriptedStatusCode = scriptedStatusCode
        self.scriptedError = scriptedError
    }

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
        log?.record("service:\(req.method)")
        return FakeResponse(request: req, statusCode: scriptedStatusCode, error: scriptedError)
    }
}

/// Records "name:before:<method>" before calling next and
/// "name:after:<status>" after.
private struct LoggingInterceptor: Interceptor {
    let name: String
    let log: EventLog

    func intercept(req: any PapyrusRequest, next: Next) async throws -> any PapyrusResponse {
        log.record("\(name):before:\(req.method)")
        let res = try await next(req)
        log.record("\(name):after:\(res.statusCode.map(String.init) ?? "nil")")
        return res
    }
}

/// Returns a canned response without ever calling `next`.
private struct ShortCircuitInterceptor: Interceptor {
    let log: EventLog
    let response: FakeResponse

    func intercept(req: any PapyrusRequest, next: Next) async throws -> any PapyrusResponse {
        log.record("short-circuit:\(req.method)")
        return response
    }
}

/// Throws without calling `next`.
private struct ThrowingInterceptor: Interceptor {
    let log: EventLog

    func intercept(req: any PapyrusRequest, next: Next) async throws -> any PapyrusResponse {
        log.record("throwing:\(req.method)")
        throw TestChainError.boom
    }
}

/// Records inner errors, then rethrows them.
private struct RethrowingInterceptor: Interceptor {
    let log: EventLog

    func intercept(req: any PapyrusRequest, next: Next) async throws -> any PapyrusResponse {
        do {
            return try await next(req)
        } catch {
            log.record("outer:caught")
            throw error
        }
    }
}

/// Appends its tag to the `X-Trace` header.
private struct AppendingHeaderModifier: RequestModifier {
    let tag: String

    func modify(req: inout RequestBuilder) throws {
        let existing = req.headers[.xTrace].map { $0 + "+" } ?? ""
        try req.addHeader("X-Trace", value: existing + tag)
    }
}

extension HTTPField.Name {
    fileprivate static let xTrace = HTTPField.Name("X-Trace")!
}
