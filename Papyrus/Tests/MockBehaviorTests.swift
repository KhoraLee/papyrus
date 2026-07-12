import XCTest
@testable import Papyrus

/// F-05 `MockBehavior`: delay formula, probability rolls, clamps, and
/// cancellation — with injected random/sleeper.
final class MockBehaviorTests: XCTestCase {

    private func behavior(
        delay: TimeInterval = 0,
        variancePercent: Int = 0,
        failurePercent: Int = 0,
        errorPercent: Int = 0,
        random: @escaping @Sendable () -> Double
    ) -> (MockBehavior, SleepRecorder) {
        let recorder = SleepRecorder()
        let behavior = MockBehavior(
            delay: delay,
            variancePercent: variancePercent,
            failurePercent: failurePercent,
            errorPercent: errorPercent,
            random: random,
            sleeper: { recorder.record($0) }
        )
        return (behavior, recorder)
    }

    // MARK: - Delay formula

    func testDelayVarianceFormula() async throws {
        // delay × (1 − v/100 + r·2v/100): r=0 → 0.6, r=0.5 → 1.0,
        // r≈1 → ≈1.4.
        for (roll, expected) in [(0.0, 0.6), (0.5, 1.0), (0.999, 1.3992)] {
            let (behavior, sleeps) = behavior(delay: 1.0, variancePercent: 40, random: { roll })
            try await behavior.simulate()
            XCTAssertEqual(sleeps.delays.count, 1)
            XCTAssertEqual(sleeps.delays[0], expected, accuracy: 1e-9)
        }
    }

    func testZeroVarianceIsFixedDelay() async throws {
        let (behavior, sleeps) = behavior(delay: 0.25, random: { 0.9 })
        try await behavior.simulate()
        XCTAssertEqual(sleeps.delays, [0.25])
    }

    func testNeutralDefaultNeverSleeps() async throws {
        let (behavior, sleeps) = behavior(random: { 0.9 })
        try await behavior.simulate()
        XCTAssertTrue(sleeps.delays.isEmpty)
    }

    // MARK: - Rolls

    func testFailureRollBoundary() async throws {
        // failurePercent 3: r=0.029 (2.9 < 3) fails, r=0.031 passes.
        let (failing, _) = behavior(failurePercent: 3, random: { 0.029 })
        do {
            try await failing.simulate()
            XCTFail("Expected a simulated failure")
        } catch let error as PapyrusError {
            XCTAssertEqual(error.message, "Simulated transport failure.")
        }

        let (passing, _) = behavior(failurePercent: 3, random: { 0.031 })
        try await passing.simulate()
    }

    func testErrorRollAfterFailurePasses() async throws {
        // failure 3 (roll 5 passes), error 10 (roll 5 hits) → errorError,
        // matching validate()'s message shape.
        let (behavior, _) = behavior(failurePercent: 3, errorPercent: 10, random: { 0.05 })
        do {
            try await behavior.simulate()
            XCTFail("Expected a simulated HTTP error")
        } catch let error as PapyrusError {
            XCTAssertEqual(error.message, "Unsuccessful status code: 500.")
        }
    }

    func testFailureWinsWhenBothRollsHit() async throws {
        let (behavior, _) = behavior(failurePercent: 100, errorPercent: 100, random: { 0.5 })
        do {
            try await behavior.simulate()
            XCTFail("Expected a simulated failure")
        } catch let error as PapyrusError {
            XCTAssertEqual(error.message, "Simulated transport failure.")
        }
    }

    // MARK: - Clamps and profile

    func testPercentClamping() {
        let clamped = MockBehavior(variancePercent: -5, failurePercent: 150, errorPercent: -1)
        XCTAssertEqual(clamped.variancePercent, 0)
        XCTAssertEqual(clamped.failurePercent, 100)
        XCTAssertEqual(clamped.errorPercent, 0)
    }

    func testSimulatedProfileMatchesRetrofitMock() {
        let profile = MockBehavior.simulated()
        XCTAssertEqual(profile.delay, 2)
        XCTAssertEqual(profile.variancePercent, 40)
        XCTAssertEqual(profile.failurePercent, 3)
        XCTAssertEqual(profile.errorPercent, 0)
    }

    // MARK: - Cancellation

    func testCancellationDuringSleepPropagates() async throws {
        // Real Task.sleep via the public init; the task is cancelled up
        // front so the sleep throws immediately.
        let behavior = MockBehavior(delay: 60)
        let task = Task {
            try await behavior.simulate()
        }
        task.cancel()

        do {
            try await task.value
            XCTFail("Expected CancellationError")
        } catch {
            XCTAssertTrue(error is CancellationError, "Expected CancellationError, got \(error)")
        }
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
