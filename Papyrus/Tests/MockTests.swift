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
}

@Mock
fileprivate protocol _Counter {
    @GET("count/:id")
    func get(id: Int) async throws -> Int
}
