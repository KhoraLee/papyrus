import MacroTesting
@testable
import PapyrusPlugin
import XCTest

final class MockMacroTests: XCTestCase {
    func testRequireProtocol() {
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            struct MyService {
            }
            """
        } diagnostics: {
            """
            @Mock
            struct MyService {
                   ┬────────
                   ╰─ 🛑 APIs must be protocols for now
            }
            """
        }
    }

    func testGenericFunctionsNotSupported() {
        // Registered mocks are stored as closures keyed by function name,
        // and Swift has no values of generic function type — so a generic
        // requirement cannot be mocked. Must be an error, not broken code.
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            protocol Foo {
                @GET("/bar")
                func bar<T: Decodable>() async throws -> T

                @GET("/baz")
                func baz<T: Decodable & Sendable>() async throws -> T
            }
            """
        } diagnostics: {
            """
            @Mock
            protocol Foo {
                @GET("/bar")
                func bar<T: Decodable>() async throws -> T
                        ┬─────────────
                        ╰─ 🛑 @Mock does not support generic functions: mocks are stored as closures, and Swift has no closure values of generic function type.

                @GET("/baz")
                func baz<T: Decodable & Sendable>() async throws -> T
                        ┬────────────────────────
                        ╰─ 🛑 @Mock does not support generic functions: mocks are stored as closures, and Swift has no closure values of generic function type.
            }
            """
        }
    }

    func testGenericFunctionsStillExpandWithAPI() {
        // The generic-function restriction is @Mock's alone. With both
        // macros applied, the only diagnostic is @Mock's — @API accepts the
        // generic function (its expansion is pinned by
        // APIMacroGoldenTests.testGenericReturn; MacroTesting stops
        // rendering expansions once an error diagnostic is emitted, so it
        // cannot be asserted here).
        assertMacro(["API": APIMacro.self, "Mock": MockMacro.self]) {
            """
            @API
            @Mock
            protocol Foo {
                @GET("/bar")
                func bar<T: Decodable>() async throws -> T
            }
            """
        } diagnostics: {
            """
            @API
            @Mock
            protocol Foo {
                @GET("/bar")
                func bar<T: Decodable>() async throws -> T
                        ┬─────────────
                        ╰─ 🛑 @Mock does not support generic functions: mocks are stored as closures, and Swift has no closure values of generic function type.
            }
            """
        }
    }

    func testTypedThrowsNotSupported() {
        // MC-C7: the typed-throws diagnostic lives in the shared parse, so
        // @Mock reports it exactly like @API.
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            protocol Foo {
                @GET("/bar")
                func bar() async throws(MyError) -> String
            }
            """
        } diagnostics: {
            """
            @Mock
            protocol Foo {
                @GET("/bar")
                func bar() async throws(MyError) -> String
                                 ┬──────────────
                                 ╰─ 🛑 Typed throws is not supported: generated endpoints also throw Papyrus errors (e.g. `PapyrusError`), so the function must use untyped `async throws`.
            }
            """
        }
    }

    func testIncompatibleAttributesDroppedWithWarning() {
        // Known-incompatible attributes would not compile on the generated
        // mock either; @Mock emits the same warning as @API when dropping
        // them.
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            protocol Foo {
                @objc
                @GET("/bar")
                func bar() async throws -> String
            }
            """
        } diagnostics: {
            """
            @Mock
            protocol Foo {
                @objc
                ┬────
                ╰─ ⚠️ '@objc' is dropped from the generated declaration: the generated type cannot be exposed to Objective-C
                @GET("/bar")
                func bar() async throws -> String
            }
            """
        } expansion: {
            """
            protocol Foo {
                @objc
                @GET("/bar")
                func bar() async throws -> String
            }

            final class FooMock: Foo, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated func bar() async throws -> String {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["bar"] as? @Sendable () async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                nonisolated func mockBar(mock: @escaping @Sendable () async throws -> String) {
                    mocks.withLock { resource in
                        resource["bar"] = mock
                    }
                }
            }
            """
        }
    }

    func testMockUnknownProtocolAttributeDroppedWithWarning() {
        // Parity with @API: an unrecognized protocol-level attribute is not
        // propagated to the generated mock (its `nonisolated` members
        // legally witness isolated async requirements), with the same
        // warning.
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            @Foo
            protocol UnknownService {
                @GET("users")
                func list() async throws -> String
            }
            """
        } diagnostics: {
            """
            @Mock
            @Foo
            ┬───
            ╰─ ⚠️ '@Foo' is not propagated from the protocol to the generated type: Papyrus does not recognize it. If it is a global actor, the generated type still conforms — its nonisolated async members satisfy isolated async requirements.
            protocol UnknownService {
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            @Foo
            protocol UnknownService {
                @GET("users")
                func list() async throws -> String
            }

            final class UnknownServiceMock: UnknownService, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated func list() async throws -> String {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["list"] as? @Sendable () async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                nonisolated func mockList(mock: @escaping @Sendable () async throws -> String) {
                    mocks.withLock { resource in
                        resource["list"] = mock
                    }
                }
            }
            """
        }
    }

    func testMockerIsInvokedOutsideTheLock() {
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            protocol MyService {
                @GET("some/path")
                func myQuery(id userId: String) async throws -> String

                @POST("update")
                func update() async throws
            }
            """
        } expansion: {
            """
            protocol MyService {
                @GET("some/path")
                func myQuery(id userId: String) async throws -> String

                @POST("update")
                func update() async throws
            }

            final class MyServiceMock: MyService, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated func myQuery(id userId: String) async throws -> String {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["myQuery"] as? @Sendable (String) async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(userId)
                }

                nonisolated func mockMyQuery(mock: @escaping @Sendable (String) async throws -> String) {
                    mocks.withLock { resource in
                        resource["myQuery"] = mock
                    }
                }

                nonisolated func update() async throws {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["update"] as? @Sendable () async throws -> Void
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                nonisolated func mockUpdate(mock: @escaping @Sendable () async throws -> Void) {
                    mocks.withLock { resource in
                        resource["update"] = mock
                    }
                }
            }
            """
        }
    }
}
