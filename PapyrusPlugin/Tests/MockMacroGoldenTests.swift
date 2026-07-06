import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// Characterization ("golden") tests pinning the CURRENT expansion output of
/// `MockMacro`, beyond what `MockMacroTests` already covers.
final class MockMacroGoldenTests: XCTestCase {

    // MARK: - Parameter kinds

    func testMockParameterKinds() {
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            protocol MixedService {
                @POST("users/:id/posts")
                func post(id: Path<Int>, draft: Query<Bool>, token: Header<String>, content: Body<PostBody>) async throws -> String

                @GET("users")
                func search(limit: Query<Int>, plain: String) async throws -> [User]
            }
            """
        } expansion: {
            """
            protocol MixedService {
                @POST("users/:id/posts")
                func post(id: Path<Int>, draft: Query<Bool>, token: Header<String>, content: Body<PostBody>) async throws -> String

                @GET("users")
                func search(limit: Query<Int>, plain: String) async throws -> [User]
            }

            final class MixedServiceMock: MixedService {
                private let notMockedError: any Error
                private let mocks: Papyrus.ResourceMutex<[String: Any]> = .init(resource: [:])

                init(notMockedError: any Error = PapyrusError("Not mocked")) {
                    self.notMockedError = notMockedError
                }

                func post(id: Path<Int>, draft: Query<Bool>, token: Header<String>, content: Body<PostBody>) async throws -> String {
                    let mocker = mocks.withLock { resource in
                        resource["post"] as? (Path<Int>, Query<Bool>, Header<String>, Body<PostBody>) async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(id, draft, token, content)
                }

                func mockPost(mock: @escaping (Path<Int>, Query<Bool>, Header<String>, Body<PostBody>) async throws -> String) {
                    mocks.withLock { resource in
                        resource["post"] = mock
                    }
                }

                func search(limit: Query<Int>, plain: String) async throws -> [User] {
                    let mocker = mocks.withLock { resource in
                        resource["search"] as? (Query<Int>, String) async throws -> [User]
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(limit, plain)
                }

                func mockSearch(mock: @escaping (Query<Int>, String) async throws -> [User]) {
                    mocks.withLock { resource in
                        resource["search"] = mock
                    }
                }
            }
            """
        }
    }

    // MARK: - Access levels

    func testMockPublicProtocol() {
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            public protocol PublicService {
                @GET("users")
                func list() async throws -> String

                @POST("users")
                func create(name: String) async throws
            }
            """
        } expansion: {
            """
            public protocol PublicService {
                @GET("users")
                func list() async throws -> String

                @POST("users")
                func create(name: String) async throws
            }

            public final class PublicServiceMock: PublicService {
                private let notMockedError: any Error
                private let mocks: Papyrus.ResourceMutex<[String: Any]> = .init(resource: [:])

                public init(notMockedError: any Error = PapyrusError("Not mocked")) {
                    self.notMockedError = notMockedError
                }

                public func list() async throws -> String {
                    let mocker = mocks.withLock { resource in
                        resource["list"] as? () async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                public func mockList(mock: @escaping () async throws -> String) {
                    mocks.withLock { resource in
                        resource["list"] = mock
                    }
                }

                public func create(name: String) async throws {
                    let mocker = mocks.withLock { resource in
                        resource["create"] as? (String) async throws -> Void
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(name)
                }

                public func mockCreate(mock: @escaping (String) async throws -> Void) {
                    mocks.withLock { resource in
                        resource["create"] = mock
                    }
                }
            }
            """
        }
    }

    func testMockExplicitInternalProtocol() {
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            internal protocol InternalService {
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            internal protocol InternalService {
                @GET("users")
                func list() async throws -> String
            }

            internal final class InternalServiceMock: InternalService {
                private let notMockedError: any Error
                private let mocks: Papyrus.ResourceMutex<[String: Any]> = .init(resource: [:])

                internal init(notMockedError: any Error = PapyrusError("Not mocked")) {
                    self.notMockedError = notMockedError
                }

                internal func list() async throws -> String {
                    let mocker = mocks.withLock { resource in
                        resource["list"] as? () async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                internal func mockList(mock: @escaping () async throws -> String) {
                    mocks.withLock { resource in
                        resource["list"] = mock
                    }
                }
            }
            """
        }
    }

    // MARK: - Swift attributes on endpoints

    func testMockDropsPreservedAttributes() {
        // NOTE: current behavior — unlike APIMacro, MockMacro does not carry
        // @discardableResult/@available/@MainActor over to the generated
        // mock functions. Pinned as-is; see audit (attribute preservation).
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            protocol AttributedService {
                @discardableResult
                @available(iOS 15.0, *)
                @MainActor
                @GET("users")
                func list() async throws -> Bool
            }
            """
        } expansion: {
            """
            protocol AttributedService {
                @discardableResult
                @available(iOS 15.0, *)
                @MainActor
                @GET("users")
                func list() async throws -> Bool
            }

            final class AttributedServiceMock: AttributedService {
                private let notMockedError: any Error
                private let mocks: Papyrus.ResourceMutex<[String: Any]> = .init(resource: [:])

                init(notMockedError: any Error = PapyrusError("Not mocked")) {
                    self.notMockedError = notMockedError
                }

                func list() async throws -> Bool {
                    let mocker = mocks.withLock { resource in
                        resource["list"] as? () async throws -> Bool
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                func mockList(mock: @escaping () async throws -> Bool) {
                    mocks.withLock { resource in
                        resource["list"] = mock
                    }
                }
            }
            """
        }
    }
}
