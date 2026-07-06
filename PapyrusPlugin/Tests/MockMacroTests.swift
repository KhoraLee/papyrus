import MacroTesting
@testable
import PapyrusPlugin
import XCTest

final class MockMacroTests: XCTestCase {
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

            final class MyServiceMock: MyService {
                private let notMockedError: any Error
                private let mocks: Papyrus.ResourceMutex<[String: Any]> = .init(resource: [:])

                init(notMockedError: any Error = PapyrusError("Not mocked")) {
                    self.notMockedError = notMockedError
                }

                func myQuery(id userId: String) async throws -> String {
                    let mocker = mocks.withLock { resource in
                        resource["myQuery"] as? (String) async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(userId)
                }

                func mockMyQuery(mock: @escaping (String) async throws -> String) {
                    mocks.withLock { resource in
                        resource["myQuery"] = mock
                    }
                }

                func update() async throws {
                    let mocker = mocks.withLock { resource in
                        resource["update"] as? () async throws -> Void
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                func mockUpdate(mock: @escaping () async throws -> Void) {
                    mocks.withLock { resource in
                        resource["update"] = mock
                    }
                }
            }
            """
        }
    }
}
