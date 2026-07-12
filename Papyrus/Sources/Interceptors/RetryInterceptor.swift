import Foundation

/// When and how ``RetryInterceptor`` retries (F-06, upstream #38/#53).
public struct RetryPolicy: Sendable {
    /// The delay between attempts. A struct with static factories rather
    /// than an enum: enum cases with defaulted associated values are not
    /// source-guaranteed on the 5.9 floor.
    public struct Backoff: Sendable {
        enum Kind: Sendable {
            case fixed(TimeInterval)
            case exponential(base: TimeInterval, multiplier: Double, maxDelay: TimeInterval, jitter: Double)
        }

        let kind: Kind

        /// The same delay before every retry. No jitter, and — unlike
        /// `exponential` — no cap on a server's `Retry-After` value.
        public static func fixed(_ delay: TimeInterval) -> Backoff {
            Backoff(kind: .fixed(delay))
        }

        /// `delay(n) = min(base × multiplier^(n−1), maxDelay)`, then
        /// `delay ×= 1 + (2r − 1) × jitter` with `r ∈ [0, 1)`.
        public static func exponential(
            base: TimeInterval = 0.5,
            multiplier: Double = 2.0,
            maxDelay: TimeInterval = 30,
            jitter: Double = 0.1
        ) -> Backoff {
            Backoff(kind: .exponential(base: base, multiplier: multiplier, maxDelay: maxDelay, jitter: jitter))
        }
    }

    /// Total attempts including the first. 3 = one initial call plus up to
    /// two retries. Values below 1 are clamped to 1.
    public var maxAttempts: Int
    public var backoff: Backoff
    /// When true, a `Retry-After` response header (delta-seconds or
    /// HTTP-date) overrides the computed backoff delay. With `exponential`
    /// backoff the server value is clamped to `maxDelay`; with `fixed` it
    /// is honored as-is, uncapped — use `exponential` (or false) if a
    /// misbehaving server must not park the task for an hour. The sleep
    /// remains Task-cancellable either way.
    public var respectRetryAfter: Bool
    /// Retry when ANY condition returns true (OR), checked before each
    /// possible retry. Empty means never retry.
    public var conditions: [@Sendable (any PapyrusRequest, any PapyrusResponse) -> Bool]

    public init(
        maxAttempts: Int = 3,
        backoff: Backoff = .exponential(),
        respectRetryAfter: Bool = true,
        conditions: [@Sendable (any PapyrusRequest, any PapyrusResponse) -> Bool] = [RetryPolicy.defaultCondition]
    ) {
        self.maxAttempts = Swift.max(1, maxAttempts)
        self.backoff = backoff
        self.respectRetryAfter = respectRetryAfter
        self.conditions = conditions
    }

    /// Retries only idempotent methods (GET/HEAD/PUT/DELETE/OPTIONS/TRACE)
    /// whose response is either a retryable status (408, 429, 500, 502,
    /// 503, 504) or a transient transport `URLError` (timed out, connection
    /// lost, cannot connect, DNS failure, offline — this fork surfaces
    /// transport errors on `response.error`, audit m17). Non-idempotent
    /// methods need an explicit custom condition. Note for streaming heads
    /// (F-03): `error` is always nil there, so only the status branch can
    /// fire.
    public static let defaultCondition: @Sendable (any PapyrusRequest, any PapyrusResponse) -> Bool = { request, response in
        let idempotentMethods: Set<String> = ["GET", "HEAD", "PUT", "DELETE", "OPTIONS", "TRACE"]
        guard idempotentMethods.contains(request.method.uppercased()) else { return false }

        if let statusCode = response.statusCode, [408, 429, 500, 502, 503, 504].contains(statusCode) {
            return true
        }

        let transientCodes: Set<URLError.Code> = [
            .timedOut, .networkConnectionLost, .cannotConnectToHost,
            .dnsLookupFailed, .notConnectedToInternet,
        ]
        if let urlError = response.error as? URLError, transientCodes.contains(urlError.code) {
            return true
        }

        return false
    }
}

/// Retries failed requests per a ``RetryPolicy`` (F-06). A plain
/// `Interceptor` — put it at the FRONT of the `interceptors` array (first
/// registered = outermost) so each retry re-runs the inner interceptors
/// (logging, auth freshening, ...); `RequestModifier`s run once per request
/// in `createRequest` and are NOT re-run on retries — refresh-style logic
/// belongs in an inner interceptor. On exhaustion the LAST response is
/// returned, not thrown: failure flows through `response.error`/status and
/// `validate()` renders the final verdict, per this library's convention.
/// Errors thrown by `next` itself (custom services) are not retried.
public final class RetryInterceptor: Interceptor {
    public let policy: RetryPolicy
    // Injectable for deterministic tests (@testable); defaults are
    // Task.sleep and a uniform [0, 1) roll.
    let sleeper: @Sendable (TimeInterval) async throws -> Void
    let random: @Sendable () -> Double

    public convenience init(_ policy: RetryPolicy = RetryPolicy()) {
        self.init(
            policy: policy,
            sleeper: { seconds in
                // Clamped: UInt64.init(Double) traps on overflow, and an
                // absurd delay (a hostile Retry-After, a typo'd backoff)
                // must not crash the library (A7). 9e18ns ≈ 285 years.
                let nanoseconds = Swift.max(0, seconds) * 1_000_000_000
                try await Task.sleep(nanoseconds: UInt64(Swift.min(nanoseconds, 9e18)))
            },
            random: { Double.random(in: 0..<1) }
        )
    }

    init(
        policy: RetryPolicy,
        sleeper: @escaping @Sendable (TimeInterval) async throws -> Void,
        random: @escaping @Sendable () -> Double
    ) {
        self.policy = policy
        self.sleeper = sleeper
        self.random = random
    }

    public func intercept(req: any PapyrusRequest, next: Next) async throws -> any PapyrusResponse {
        var attempt = 1
        while true {
            let response = try await next(req)
            guard attempt < policy.maxAttempts, shouldRetry(req, response) else {
                return response
            }

            // Task.sleep propagates cancellation, aborting the retry loop.
            try await sleeper(delay(forAttempt: attempt, response: response))
            attempt += 1
        }
    }

    private func shouldRetry(_ request: any PapyrusRequest, _ response: any PapyrusResponse) -> Bool {
        policy.conditions.contains { $0(request, response) }
    }

    /// The delay before the retry following attempt `attempt` (1-based).
    private func delay(forAttempt attempt: Int, response: any PapyrusResponse) -> TimeInterval {
        let computed: TimeInterval
        var cap: TimeInterval?
        switch policy.backoff.kind {
        case .fixed(let delay):
            computed = delay
        case .exponential(let base, let multiplier, let maxDelay, let jitter):
            var delay = Swift.min(base * pow(multiplier, Double(attempt - 1)), maxDelay)
            delay *= 1 + (2 * random() - 1) * jitter
            computed = delay
            cap = maxDelay
        }

        guard policy.respectRetryAfter,
              let header = response[header: "Retry-After"],
              let retryAfter = Self.parseRetryAfter(header) else {
            return computed
        }

        return cap.map { Swift.min(retryAfter, $0) } ?? retryAfter
    }

    /// `Retry-After` is delta-seconds or an HTTP-date (RFC 9110); a date in
    /// the past means 0.
    private static func parseRetryAfter(_ value: String) -> TimeInterval? {
        if let seconds = TimeInterval(value.trimmingCharacters(in: .whitespaces)) {
            return Swift.max(0, seconds)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: value) else { return nil }
        return Swift.max(0, date.timeIntervalSinceNow)
    }
}
