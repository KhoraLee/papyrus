import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// Characterization tests for `DecoratorMacro`, the no-op peer macro backing
/// all marker attributes (@Headers, @JSON, @GET, @KeyMapping, ...). It exists
/// only so the attributes are valid Swift; `APIMacro`/`MockMacro` read the
/// attribute syntax themselves. Pins that expansion produces no peers and the
/// attribute itself is consumed.
final class DecoratorMacroTests: XCTestCase {
    func testHeadersOnFunctionExpandsToNothing() {
        assertMacro(["Headers": DecoratorMacro.self]) {
            """
            protocol MyService {
                @Headers(["X-Custom": "Value"])
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol MyService {
                @GET("users")
                func list() async throws -> String
            }
            """
        }
    }

    func testHTTPMethodOnFunctionExpandsToNothing() {
        assertMacro(["GET": DecoratorMacro.self]) {
            """
            protocol MyService {
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol MyService {
                func list() async throws -> String
            }
            """
        }
    }

    func testKeyMappingOnProtocolExpandsToNothing() {
        assertMacro(["KeyMapping": DecoratorMacro.self]) {
            """
            @KeyMapping(.snakeCase)
            protocol MyService {
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol MyService {
                @GET("users")
                func list() async throws -> String
            }
            """
        }
    }
}
