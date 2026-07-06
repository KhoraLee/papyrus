import XCTest
@testable import Papyrus

final class ResourceMutexTests: XCTestCase {
    /// Many concurrent tasks mutating the protected resource must yield a
    /// consistent final state: 100 concurrent appends produce exactly 100
    /// elements, with none lost to a data race.
    func testConcurrentMutationYieldsConsistentState() async {
        let mutex = ResourceMutex<[Int]>(resource: [])

        await withTaskGroup(of: Void.self) { group in
            for i in 0..<100 {
                group.addTask {
                    mutex.withLock { resource in
                        resource.append(i)
                    }
                }
            }
        }

        let values = mutex.withLock { $0 }
        XCTAssertEqual(values.count, 100)
        XCTAssertEqual(Set(values), Set(0..<100))
    }

    /// Concurrent reads interleaved with writes never observe torn state.
    func testConcurrentReadersAndWriters() async {
        let mutex = ResourceMutex<(Int, Int)>(resource: (0, 0))

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<50 {
                group.addTask {
                    mutex.withLock { resource in
                        resource.0 += 1
                        resource.1 += 1
                    }
                }
                group.addTask {
                    let (a, b) = mutex.withLock { $0 }
                    // Both fields are always updated inside a single critical
                    // section, so they can never diverge.
                    XCTAssertEqual(a, b)
                }
            }
        }

        let (a, b) = mutex.withLock { $0 }
        XCTAssertEqual(a, 50)
        XCTAssertEqual(b, 50)
    }

    /// The throwing `withLock` overload propagates errors and releases the
    /// lock so subsequent accesses still work.
    func testThrowingWithLockReleasesLock() {
        struct TestError: Error {}
        let mutex = ResourceMutex<Int>(resource: 0)

        XCTAssertThrowsError(
            try mutex.withLock { (_: inout Int) -> Void in throw TestError() }
        )

        // If the lock were still held, this would deadlock.
        let value = mutex.withLock { resource -> Int in
            resource += 1
            return resource
        }
        XCTAssertEqual(value, 1)
    }

    /// Compile-time check: `ResourceMutex<R>` is `Sendable` when `R` is.
    ///
    /// The inverse cannot be asserted in code (a negative Sendable check is
    /// not expressible), but with the conditional
    /// `extension ResourceMutex: @unchecked Sendable where R: Sendable`,
    /// substituting a non-Sendable `R` (e.g. a class with mutable state and
    /// no Sendable conformance) makes `requiresSendable` fail to compile —
    /// verified manually.
    func testResourceMutexOfSendableIsSendable() {
        requiresSendable(ResourceMutex<[String]>.self)
        requiresSendable(ResourceMutex<Int>.self)
    }
}

/// Compile-time assertion that a type conforms to `Sendable`.
func requiresSendable<T: Sendable>(_: T.Type) {}
