import HTTPTypes
import XCTest
@testable import Papyrus

/// F-06 `RetryInterceptor`: policy semantics with injected sleeper/random.
final class RetryInterceptorTests: XCTestCase {

    // MARK: - Helpers

    /// An interceptor with recording sleeper and fixed random roll.
    private func makeInterceptor(
        _ policy: RetryPolicy,
        random: Double = 0
    ) -> (RetryInterceptor, SleepRecorder) {
        let recorder = SleepRecorder()
        let interceptor = RetryInterceptor(
            policy: policy,
            sleeper: { recorder.record($0) },
            random: { random }
        )
        return (interceptor, recorder)
    }

    /// A `next` that returns scripted responses in order (repeating the
    /// last one) and counts calls.
    private func scriptedNext(_ responses: [ScriptedResponse]) -> (Interceptor.Next, CallCounter) {
        let counter = CallCounter()
        let next: Interceptor.Next = { _ in
            let call = counter.increment()
            return responses[Swift.min(call - 1, responses.count - 1)]
        }
        return (next, counter)
    }

    private func get(_ path: String = "/x") -> FakeRequest {
        FakeRequest(url: URL(string: "https://example.com\(path)"), method: "GET", headers: [:], body: nil)
    }

    // MARK: - Core loop

    func testRetriesUntilSuccessAndRecordsDelays() async throws {
        // 5xx twice then 200: three calls total, final 200 returned, two
        // recorded exponential delays (jitter 0 via fixed roll r=0.5).
        let (interceptor, sleeps) = makeInterceptor(
            RetryPolicy(maxAttempts: 3, backoff: .exponential(base: 0.5, multiplier: 2, maxDelay: 30, jitter: 0)),
            random: 0.5
        )
        let (next, counter) = scriptedNext([
            ScriptedResponse(statusCode: 503),
            ScriptedResponse(statusCode: 502),
            ScriptedResponse(statusCode: 200),
        ])

        let response = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(counter.count, 3)
        XCTAssertEqual(sleeps.delays, [0.5, 1.0])
    }

    func testExhaustionReturnsLastResponseInsteadOfThrowing() async throws {
        let (interceptor, _) = makeInterceptor(RetryPolicy(maxAttempts: 3, backoff: .fixed(0)))
        let (next, counter) = scriptedNext([ScriptedResponse(statusCode: 503)])

        let response = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(response.statusCode, 503)
        XCTAssertEqual(counter.count, 3)
    }

    func testMaxAttemptsOneNeverRetries() async throws {
        let (interceptor, sleeps) = makeInterceptor(RetryPolicy(maxAttempts: 1))
        let (next, counter) = scriptedNext([ScriptedResponse(statusCode: 503)])

        _ = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(counter.count, 1)
        XCTAssertTrue(sleeps.delays.isEmpty)
    }

    func testMaxAttemptsClampedToOne() {
        // A7: no crashes — nonsense values clamp instead of trapping.
        XCTAssertEqual(RetryPolicy(maxAttempts: 0).maxAttempts, 1)
        XCTAssertEqual(RetryPolicy(maxAttempts: -3).maxAttempts, 1)
    }

    func testEmptyConditionsNeverRetry() async throws {
        let (interceptor, _) = makeInterceptor(RetryPolicy(maxAttempts: 3, conditions: []))
        let (next, counter) = scriptedNext([ScriptedResponse(statusCode: 503)])

        _ = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(counter.count, 1)
    }

    // MARK: - Default condition

    func testDefaultConditionSkipsNonIdempotentMethods() async throws {
        let (interceptor, _) = makeInterceptor(RetryPolicy(maxAttempts: 3))
        let (next, counter) = scriptedNext([ScriptedResponse(statusCode: 503)])
        let post = FakeRequest(url: URL(string: "https://example.com/x"), method: "POST", headers: [:], body: nil)

        _ = try await interceptor.intercept(req: post, next: next)
        XCTAssertEqual(counter.count, 1)

        // Same status, GET: retried.
        let (next2, counter2) = scriptedNext([ScriptedResponse(statusCode: 503)])
        _ = try await interceptor.intercept(req: get(), next: next2)
        XCTAssertEqual(counter2.count, 3)
    }

    func testDefaultConditionRetriesTransientTransportError() async throws {
        // m17: transport errors arrive on response.error, not as throws.
        let (interceptor, _) = makeInterceptor(RetryPolicy(maxAttempts: 2))
        let (next, counter) = scriptedNext([
            ScriptedResponse(statusCode: nil, error: URLError(.timedOut)),
            ScriptedResponse(statusCode: 200),
        ])

        let response = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(counter.count, 2)
    }

    func testDefaultConditionIgnoresNonTransientError() async throws {
        let (interceptor, _) = makeInterceptor(RetryPolicy(maxAttempts: 3))
        let (next, counter) = scriptedNext([
            ScriptedResponse(statusCode: nil, error: URLError(.cancelled)),
        ])

        _ = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(counter.count, 1)
    }

    // MARK: - Backoff math

    func testJitterMappingFormula() async throws {
        // r = 0.75 → (2r−1)·jitter = +0.05 → delays ×1.05 (spec §3 pinned
        // mapping: delay ×= 1 + (2r − 1) × jitter).
        let (interceptor, sleeps) = makeInterceptor(
            RetryPolicy(maxAttempts: 3, backoff: .exponential(base: 0.5, multiplier: 2, maxDelay: 30, jitter: 0.1)),
            random: 0.75
        )
        let (next, _) = scriptedNext([ScriptedResponse(statusCode: 503)])

        _ = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(sleeps.delays.count, 2)
        XCTAssertEqual(sleeps.delays[0], 0.525, accuracy: 1e-9)
        XCTAssertEqual(sleeps.delays[1], 1.05, accuracy: 1e-9)
    }

    func testExponentialMaxDelayCap() async throws {
        let (interceptor, sleeps) = makeInterceptor(
            RetryPolicy(maxAttempts: 4, backoff: .exponential(base: 10, multiplier: 10, maxDelay: 15, jitter: 0))
        )
        let (next, _) = scriptedNext([ScriptedResponse(statusCode: 503)])

        _ = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(sleeps.delays, [10, 15, 15])
    }

    // MARK: - Retry-After

    func testRetryAfterSecondsOverridesBackoff() async throws {
        let (interceptor, sleeps) = makeInterceptor(
            RetryPolicy(maxAttempts: 2, backoff: .exponential(base: 0.5, multiplier: 2, maxDelay: 30, jitter: 0))
        )
        let (next, _) = scriptedNext([
            ScriptedResponse(statusCode: 503, headers: [HTTPField.Name("retry-after")!: "2"]),
        ])

        _ = try await interceptor.intercept(req: get(), next: next)
        // Case-insensitive header lookup (HTTPFields — m11 endgame).
        XCTAssertEqual(sleeps.delays, [2.0])
    }

    func testRetryAfterClampedByExponentialMaxDelayButNotFixed() async throws {
        let response = ScriptedResponse(statusCode: 503, headers: [.retryAfter: "3600"])

        let (exponential, expSleeps) = makeInterceptor(
            RetryPolicy(maxAttempts: 2, backoff: .exponential(base: 0.5, multiplier: 2, maxDelay: 30, jitter: 0))
        )
        let (next1, _) = scriptedNext([response])
        _ = try await exponential.intercept(req: get(), next: next1)
        XCTAssertEqual(expSleeps.delays, [30])

        // fixed: the server's value is honored uncapped (documented).
        let (fixed, fixedSleeps) = makeInterceptor(
            RetryPolicy(maxAttempts: 2, backoff: .fixed(1))
        )
        let (next2, _) = scriptedNext([response])
        _ = try await fixed.intercept(req: get(), next: next2)
        XCTAssertEqual(fixedSleeps.delays, [3600])
    }

    func testRetryAfterHTTPDateInPastMeansZero() async throws {
        let (interceptor, sleeps) = makeInterceptor(
            RetryPolicy(maxAttempts: 2, backoff: .fixed(9))
        )
        let (next, _) = scriptedNext([
            ScriptedResponse(statusCode: 503, headers: [.retryAfter: "Wed, 21 Oct 2015 07:28:00 GMT"]),
        ])

        _ = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(sleeps.delays, [0])
    }

    func testRespectRetryAfterFalseUsesBackoff() async throws {
        var policy = RetryPolicy(maxAttempts: 2, backoff: .fixed(1))
        policy.respectRetryAfter = false
        let (interceptor, sleeps) = makeInterceptor(policy)
        let (next, _) = scriptedNext([
            ScriptedResponse(statusCode: 503, headers: [.retryAfter: "3600"]),
        ])

        _ = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(sleeps.delays, [1])
    }

    // MARK: - Conditions, cancellation, chain placement

    func testCustomConditionsAreORed() async throws {
        let never: @Sendable (any PapyrusRequest, any PapyrusResponse) -> Bool = { _, _ in false }
        let always: @Sendable (any PapyrusRequest, any PapyrusResponse) -> Bool = { _, _ in true }
        let (interceptor, _) = makeInterceptor(
            RetryPolicy(maxAttempts: 2, backoff: .fixed(0), conditions: [never, always])
        )
        let (next, counter) = scriptedNext([ScriptedResponse(statusCode: 200)])

        _ = try await interceptor.intercept(req: get(), next: next)
        XCTAssertEqual(counter.count, 2)
    }

    func testCancellationDuringSleepPropagates() async throws {
        // Real Task.sleep (public init); the task is cancelled up front, so
        // the first sleep throws CancellationError after one call to next.
        let interceptor = RetryInterceptor(RetryPolicy(maxAttempts: 3, backoff: .fixed(60)))
        let (next, counter) = scriptedNext([ScriptedResponse(statusCode: 503)])
        let req = get()

        let task = Task {
            _ = try await interceptor.intercept(req: req, next: next)
        }
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch {
            XCTAssertTrue(error is CancellationError, "Expected CancellationError, got \(error)")
        }
        XCTAssertLessThanOrEqual(counter.count, 1)
    }

    func testRetryIsOutermostWhenRegisteredFirst() async throws {
        // [Retry, counter]: first registered = outermost, so the counter
        // interceptor runs once per attempt.
        let counter = CallCounter()
        let counting = ClosureInterceptor { req, next in
            _ = counter.increment()
            return try await next(req)
        }
        let retry = RetryInterceptor(
            policy: RetryPolicy(maxAttempts: 3, backoff: .fixed(0)),
            sleeper: { _ in },
            random: { 0 }
        )
        let service = Always503Service()
        let provider = Provider(baseURL: "https://example.com", http: service, interceptors: [retry, counting])
        var req = provider.newBuilder(method: "GET", path: "x")
        let response = try await provider.request(&req)

        XCTAssertEqual(response.statusCode, 503)
        XCTAssertEqual(counter.count, 3)
    }
}

// MARK: - Fakes

private struct FakeRequest: PapyrusRequest {
    var url: URL?
    var method: String
    var headers: HTTPFields
    var body: Data?
}

private struct ScriptedResponse: PapyrusResponse {
    var request: (any PapyrusRequest)? = nil
    var body: Data? = nil
    var headers: HTTPFields? = nil
    var statusCode: Int? = nil
    var error: (any Error)? = nil

    init(statusCode: Int?, headers: HTTPFields? = nil, error: (any Error)? = nil) {
        self.statusCode = statusCode
        self.headers = headers
        self.error = error
    }
}

private final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _delays: [TimeInterval] = []

    var delays: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return _delays
    }

    func record(_ delay: TimeInterval) {
        lock.lock()
        _delays.append(delay)
        lock.unlock()
    }
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return _count
    }

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        _count += 1
        return _count
    }
}

private struct ClosureInterceptor: Interceptor {
    let action: @Sendable (any PapyrusRequest, Next) async throws -> any PapyrusResponse

    init(_ action: @escaping @Sendable (any PapyrusRequest, Next) async throws -> any PapyrusResponse) {
        self.action = action
    }

    func intercept(req: any PapyrusRequest, next: Next) async throws -> any PapyrusResponse {
        try await action(req, next)
    }
}

private final class Always503Service: HTTPService, @unchecked Sendable {
    func build(method: String, url: URL, headers: HTTPFields, body: Data?) -> any PapyrusRequest {
        FakeRequest(url: url, method: method, headers: headers, body: body)
    }

    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        ScriptedResponse(statusCode: 503)
    }

    func request(_ req: any PapyrusRequest, completionHandler: @escaping (any PapyrusResponse) -> Void) {
        completionHandler(ScriptedResponse(statusCode: 503))
    }
}
