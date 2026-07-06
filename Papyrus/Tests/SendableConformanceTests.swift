import XCTest
@testable import Papyrus

/// Compile-time assertions that public value types crossing concurrency
/// domains conform to `Sendable`. All of these are plain (compiler-verified)
/// conformances, not `@unchecked` — every stored property is itself Sendable.
final class SendableConformanceTests: XCTestCase {
    func testPartIsSendable() {
        requiresSendable(Part.self)
    }

    func testRouterRequestIsSendable() {
        requiresSendable(RouterRequest.self)
    }

    func testRouterResponseIsSendable() {
        requiresSendable(RouterResponse.self)
    }
}
