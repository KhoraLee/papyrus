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
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked")) {
                    self.notMockedError = notMockedError
                }

                nonisolated func bar() async throws -> String {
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
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked")) {
                    self.notMockedError = notMockedError
                }

                nonisolated func myQuery(id userId: String) async throws -> String {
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
