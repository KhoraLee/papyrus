import Foundation

/// Simulated network behavior for `@Mock` test doubles (F-05,
/// retrofit-mock's `NetworkBehavior`): a per-call delay with variance and
/// failure/error probability rolls. The default `MockBehavior()` is
/// NEUTRAL — zero delay, zero failures — so deterministic unit tests are
/// unaffected; `.simulated()` is the retrofit-mock profile.
///
/// ```swift
/// let flaky = TodosMock(behavior: MockBehavior(
///     delay: 0.3, variancePercent: 40, failurePercent: 10
/// ))
/// ```
public struct MockBehavior: Sendable {
    /// Base delay in seconds applied to every call (including calls that
    /// end in a simulated failure or a not-mocked error).
    public var delay: TimeInterval
    /// Uniform variance around `delay`:
    /// `delay × U[1 − v/100, 1 + v/100)`. Clamped to 0...100 at init.
    public var variancePercent: Int
    /// Probability (0...100, clamped at init) of throwing `failureError`
    /// after the delay — a response-less transport failure.
    public var failurePercent: Int
    public var failureError: @Sendable () -> any Error
    /// Probability (0...100, clamped at init) of throwing `errorError`
    /// after the failure roll passes. Papyrus mocks return values rather
    /// than responses, so retrofit-mock's "HTTP error response" maps to
    /// throwing what `validate()` would have thrown (decision 2).
    public var errorPercent: Int
    public var errorError: @Sendable () -> any Error

    // Injectable for deterministic tests (@testable); defaults are a
    // uniform [0, 1) roll and Task.sleep. Same pattern as RetryInterceptor.
    let random: @Sendable () -> Double
    let sleeper: @Sendable (TimeInterval) async throws -> Void

    public init(
        delay: TimeInterval = 0,
        variancePercent: Int = 0,
        failurePercent: Int = 0,
        failureError: @escaping @Sendable () -> any Error = { PapyrusError("Simulated transport failure.") },
        errorPercent: Int = 0,
        errorError: @escaping @Sendable () -> any Error = { PapyrusError("Unsuccessful status code: 500.") }
    ) {
        self.init(
            delay: delay,
            variancePercent: variancePercent,
            failurePercent: failurePercent,
            failureError: failureError,
            errorPercent: errorPercent,
            errorError: errorError,
            random: { Double.random(in: 0..<1) },
            sleeper: { seconds in
                // Clamped: UInt64.init(Double) traps on overflow (A7).
                let nanoseconds = Swift.max(0, seconds) * 1_000_000_000
                try await Task.sleep(nanoseconds: UInt64(Swift.min(nanoseconds, 9e18)))
            }
        )
    }

    init(
        delay: TimeInterval,
        variancePercent: Int,
        failurePercent: Int,
        failureError: @escaping @Sendable () -> any Error = { PapyrusError("Simulated transport failure.") },
        errorPercent: Int,
        errorError: @escaping @Sendable () -> any Error = { PapyrusError("Unsuccessful status code: 500.") },
        random: @escaping @Sendable () -> Double,
        sleeper: @escaping @Sendable (TimeInterval) async throws -> Void
    ) {
        // Out-of-range percentages clamp instead of trapping (A7).
        self.delay = delay
        self.variancePercent = Swift.min(100, Swift.max(0, variancePercent))
        self.failurePercent = Swift.min(100, Swift.max(0, failurePercent))
        self.failureError = failureError
        self.errorPercent = Swift.min(100, Swift.max(0, errorPercent))
        self.errorError = errorError
        self.random = random
        self.sleeper = sleeper
    }

    /// retrofit-mock's default profile: 2s delay ±40%, 3% failures, 0%
    /// HTTP errors.
    public static func simulated() -> MockBehavior {
        MockBehavior(delay: 2, variancePercent: 40, failurePercent: 3, errorPercent: 0)
    }

    /// Applies the delay, then rolls failure and error in that order
    /// (retrofit-mock's branch order — the delay applies to every path,
    /// including calls that end up not mocked). Cancellation during the
    /// sleep propagates as `CancellationError`.
    public func simulate() async throws {
        let variance = Double(variancePercent) / 100
        let factor = 1 - variance + random() * 2 * variance
        let computed = delay * factor
        if computed > 0 {
            try await sleeper(computed)
        }

        if random() * 100 < Double(failurePercent) {
            throw failureError()
        }

        if random() * 100 < Double(errorPercent) {
            throw errorError()
        }
    }
}
