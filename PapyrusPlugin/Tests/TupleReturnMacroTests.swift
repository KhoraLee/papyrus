import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// F-11 tuple returns: `-> (D, PapyrusResponse)` yields the decoded value
/// and the raw response together, validated like the Decodable path.
final class TupleReturnMacroTests: XCTestCase {

    func testTupleReturnValidatesAndReturnsBoth() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (User, PapyrusResponse)
            }
            """
        } expansion: {
            """
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (User, PapyrusResponse)
            }

            struct UsersAPI: Users, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func user(id: Path<Int>) async throws -> (User, PapyrusResponse) {
                    var req = builder(method: "GET", path: "/users/:id")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "user", method: "GET", pathTemplate: "/users/:id")
                    req.addParameter("id", value: id)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return (try res.decode(User.self, using: req.responseBodyDecoder), res)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testTupleReturnWithErrorBody() {
        // @ErrorBody swaps in the typed validate, same as the Decodable path.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @ErrorBody(APIErrorPayload.self)
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (User, PapyrusResponse)
            }
            """
        } expansion: {
            """
            @ErrorBody(APIErrorPayload.self)
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (User, PapyrusResponse)
            }

            struct UsersAPI: Users, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func user(id: Path<Int>) async throws -> (User, PapyrusResponse) {
                    var req = builder(method: "GET", path: "/users/:id")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "user", method: "GET", pathTemplate: "/users/:id")
                    req.addParameter("id", value: id)
                    let res = try await self.provider.request(&req)
                    try res.validate(errorType: APIErrorPayload.self, using: req.responseBodyDecoder)
                    return (try res.decode(User.self, using: req.responseBodyDecoder), res)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testNamespacedResponseAndGenericFirstElement() {
        // `Papyrus.PapyrusResponse` matches like the bare spelling, and the
        // depth-aware element split keeps `[String: Int]` intact.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Stats {
                @GET("/counts")
                func counts() async throws -> ([String: Int], Papyrus.PapyrusResponse)
            }
            """
        } expansion: {
            """
            protocol Stats {
                @GET("/counts")
                func counts() async throws -> ([String: Int], Papyrus.PapyrusResponse)
            }

            struct StatsAPI: Stats, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func counts() async throws -> ([String: Int], Papyrus.PapyrusResponse) {
                    var req = builder(method: "GET", path: "/counts")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Stats", functionName: "counts", method: "GET", pathTemplate: "/counts")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return (try res.decode([String: Int].self, using: req.responseBodyDecoder), res)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testLabeledTupleReturn() {
        // Labels are the user's; the generated unlabeled tuple converts.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (user: User, response: PapyrusResponse)
            }
            """
        } expansion: {
            """
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (user: User, response: PapyrusResponse)
            }

            struct UsersAPI: Users, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func user(id: Path<Int>) async throws -> (user: User, response: PapyrusResponse) {
                    var req = builder(method: "GET", path: "/users/:id")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "user", method: "GET", pathTemplate: "/users/:id")
                    req.addParameter("id", value: id)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return (try res.decode(User.self, using: req.responseBodyDecoder), res)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testReversedTupleOrderDiagnosed() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (PapyrusResponse, User)
            }
            """
        } diagnostics: {
            """
            @API
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (PapyrusResponse, User)
                                                      ┬─────────────────────────
                                                      ╰─ 🛑 Tuple returns put the decoded value first: use `(User, PapyrusResponse)`.
            }
            """
        }
    }

    func testMockPassesTupleThrough() {
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (User, PapyrusResponse)
            }
            """
        } expansion: {
            """
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> (User, PapyrusResponse)
            }

            final class UsersMock: Users, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated func user(id: Path<Int>) async throws -> (User, PapyrusResponse) {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["user"] as? @Sendable (Path<Int>) async throws -> (User, PapyrusResponse)
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(id)
                }

                nonisolated func mockUser(mock: @escaping @Sendable (Path<Int>) async throws -> (User, PapyrusResponse)) {
                    mocks.withLock { resource in
                        resource["user"] = mock
                    }
                }
            }
            """
        }
    }
}
