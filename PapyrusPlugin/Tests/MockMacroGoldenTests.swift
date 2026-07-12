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

            final class MixedServiceMock: MixedService, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated func post(id: Path<Int>, draft: Query<Bool>, token: Header<String>, content: Body<PostBody>) async throws -> String {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["post"] as? @Sendable (Path<Int>, Query<Bool>, Header<String>, Body<PostBody>) async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(id, draft, token, content)
                }

                nonisolated func mockPost(mock: @escaping @Sendable (Path<Int>, Query<Bool>, Header<String>, Body<PostBody>) async throws -> String) {
                    mocks.withLock { resource in
                        resource["post"] = mock
                    }
                }

                nonisolated func search(limit: Query<Int>, plain: String) async throws -> [User] {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["search"] as? @Sendable (Query<Int>, String) async throws -> [User]
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(limit, plain)
                }

                nonisolated func mockSearch(mock: @escaping @Sendable (Query<Int>, String) async throws -> [User]) {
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

            public final class PublicServiceMock: PublicService, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated public init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated public func list() async throws -> String {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["list"] as? @Sendable () async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                nonisolated public func mockList(mock: @escaping @Sendable () async throws -> String) {
                    mocks.withLock { resource in
                        resource["list"] = mock
                    }
                }

                nonisolated public func create(name: String) async throws {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["create"] as? @Sendable (String) async throws -> Void
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(name)
                }

                nonisolated public func mockCreate(mock: @escaping @Sendable (String) async throws -> Void) {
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

            internal final class InternalServiceMock: InternalService, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated internal init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated internal func list() async throws -> String {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["list"] as? @Sendable () async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                nonisolated internal func mockList(mock: @escaping @Sendable () async throws -> String) {
                    mocks.withLock { resource in
                        resource["list"] = mock
                    }
                }
            }
            """
        }
    }

    // MARK: - Swift attributes on endpoints

    func testMockPreservesEndpointAttributes() {
        // Parity with APIMacro (audit section 6 hole 4): the witness carries
        // every preserved attribute and loses `nonisolated` when one of them
        // may isolate it (@MainActor). The mock-registration helper is not a
        // witness: it only needs the known-safe attributes (its signature
        // references the same possibly-@available-gated types) and stays
        // `nonisolated` so mocks can be registered from any isolation
        // domain.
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

            final class AttributedServiceMock: AttributedService, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                @discardableResult @available(iOS 15.0, *) @MainActor func list() async throws -> Bool {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["list"] as? @Sendable () async throws -> Bool
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker()
                }

                @discardableResult @available(iOS 15.0, *) nonisolated func mockList(mock: @escaping @Sendable () async throws -> Bool) {
                    mocks.withLock { resource in
                        resource["list"] = mock
                    }
                }
            }
            """
        }
    }

    // MARK: - Protocol-level Swift attributes (MC-C9)

    func testMockProtocolLevelAvailablePropagates() {
        // A protocol-only `@available` must be re-emitted on the generated
        // class — a less-available witness type does not compile.
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            @available(iOS 15.0, *)
            protocol AvailableService {
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            @available(iOS 15.0, *)
            protocol AvailableService {
                @GET("users")
                func list() async throws -> String
            }

            @available(iOS 15.0, *) final class AvailableServiceMock: AvailableService, Sendable {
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

    func testMockProtocolLevelMainActorNotPropagated() {
        // A `@MainActor protocol` must NOT isolate the generated mock:
        // every endpoint is `async throws`, and a `nonisolated` async member
        // legally witnesses a `@MainActor` async requirement — so the class
        // stays nonisolated and `init(notMockedError:)` / `mockList(mock:)`
        // remain callable from any isolation domain (verified C3-2
        // acceptance scenario (a)).
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            @MainActor
            protocol IsolatedService {
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            @MainActor
            protocol IsolatedService {
                @GET("users")
                func list() async throws -> String
            }

            final class IsolatedServiceMock: IsolatedService, Sendable {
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
}
