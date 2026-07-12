import XCTest
@testable import Papyrus

final class MockTests: XCTestCase {
    func testNotMockedEndpointThrows() async {
        let mock = _CounterMock()
        do {
            _ = try await mock.get(id: 1)
            XCTFail("Calling an endpoint without a registered mock should throw")
        } catch {
            // Expected.
        }
    }

    /// The mock closure suspends while running and is invoked from many
    /// concurrent tasks. The generated code must not hold the pthread mutex
    /// across the suspension point: unlocking a pthread mutex from a different
    /// thread than the one that locked it is undefined behavior and was
    /// observed as EPERM/deadlock.
    func testSuspendingMockClosureFromConcurrentTasks() async throws {
        let mock = _CounterMock()
        mock.mockGet { id in
            try await Task.sleep(nanoseconds: 10_000_000)
            return id
        }

        let results = try await withThrowingTaskGroup(of: Int.self) { group in
            for id in 0..<10 {
                group.addTask {
                    try await mock.get(id: id)
                }
            }

            var collected: Set<Int> = []
            for try await value in group {
                collected.insert(value)
            }
            return collected
        }

        XCTAssertEqual(results, Set(0..<10))
    }

    // MARK: - MockBehavior integration (F-05)

    func testFailureBehaviorThrowsEvenWhenMocked() async {
        // failurePercent 100: every call fails with the simulated transport
        // error, regardless of a registered mock.
        let mock = _CounterMock(behavior: MockBehavior(failurePercent: 100))
        mock.mockGet { $0 }

        do {
            _ = try await mock.get(id: 1)
            XCTFail("Expected the simulated failure")
        } catch let error as PapyrusError {
            XCTAssertEqual(error.message, "Simulated transport failure.")
        } catch {
            XCTFail("Expected PapyrusError, got \(error)")
        }
    }

    func testFailureBehaviorPrecedesNotMockedError() async {
        // The behavior runs on every path — like retrofit-mock, an
        // unregistered endpoint still rolls (and here fails) first.
        let mock = _CounterMock(
            notMockedError: PapyrusError("not mocked"),
            behavior: MockBehavior(failurePercent: 100)
        )

        do {
            _ = try await mock.get(id: 1)
            XCTFail("Expected the simulated failure")
        } catch let error as PapyrusError {
            XCTAssertEqual(error.message, "Simulated transport failure.")
        } catch {
            XCTFail("Expected PapyrusError, got \(error)")
        }
    }

    func testNeutralDefaultBehaviorLeavesMocksUntouched() async throws {
        // MockBehavior() is neutral — the pre-F-05 construction paths and
        // semantics are unchanged (decision 1).
        let mock = _CounterMock()
        mock.mockGet { $0 }
        let value = try await mock.get(id: 7)
        XCTAssertEqual(value, 7)
    }
}

@Mock
fileprivate protocol _Counter {
    @GET("count/:id")
    func get(id: Int) async throws -> Int
}
