import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// F-02 `@ErrorBody`: typed error-body decoding wired into the generated
/// validate calls.
final class ErrorBodyMacroTests: XCTestCase {

    func testProtocolLevelAppliesToAllEndpoints() {
        // Both response shapes route through validate(errorType:using:):
        // the Void endpoint inline, the Decodable endpoint via `res`.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @ErrorBody(APIErrorPayload.self)
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> User

                @DELETE("/users/:id")
                func delete(id: Path<Int>) async throws
            }
            """
        } expansion: {
            """
            @ErrorBody(APIErrorPayload.self)
            protocol Users {
                @GET("/users/:id")
                func user(id: Path<Int>) async throws -> User

                @DELETE("/users/:id")
                func delete(id: Path<Int>) async throws
            }

            struct UsersAPI: Users, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func user(id: Path<Int>) async throws -> User {
                    var req = builder(method: "GET", path: "/users/:id")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "user", method: "GET", pathTemplate: "/users/:id")
                    req.addParameter("id", value: id)
                    let res = try await self.provider.request(&req)
                    try res.validate(errorType: APIErrorPayload.self, using: req.responseBodyDecoder)
                    return try res.decode(User.self, using: req.responseBodyDecoder)
                }

                nonisolated func delete(id: Path<Int>) async throws {
                    var req = builder(method: "DELETE", path: "/users/:id")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "delete", method: "DELETE", pathTemplate: "/users/:id")
                    req.addParameter("id", value: id)
                    try await self.provider.request(&req).validate(errorType: APIErrorPayload.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testFunctionLevelOverridesProtocolLevel() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @ErrorBody(APIErrorPayload.self)
            protocol Users {
                @ErrorBody(LegacyError.self)
                @POST("/users")
                func create(name: Field<String>) async throws -> User
            }
            """
        } expansion: {
            """
            @ErrorBody(APIErrorPayload.self)
            protocol Users {
                @ErrorBody(LegacyError.self)
                @POST("/users")
                func create(name: Field<String>) async throws -> User
            }

            struct UsersAPI: Users, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func create(name: Field<String>) async throws -> User {
                    var req = builder(method: "POST", path: "/users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "create", method: "POST", pathTemplate: "/users")
                    try req.addField("name", value: name)
                    let res = try await self.provider.request(&req)
                    try res.validate(errorType: LegacyError.self, using: req.responseBodyDecoder)
                    return try res.decode(User.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testNamespacedSpelling() {
        // `@Papyrus.ErrorBody` parses like `@ErrorBody` (C4 normalization).
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Users {
                @Papyrus.ErrorBody(APIErrorPayload.self)
                @GET("/users")
                func users() async throws -> [User]
            }
            """
        } expansion: {
            """
            protocol Users {
                @Papyrus.ErrorBody(APIErrorPayload.self)
                @GET("/users")
                func users() async throws -> [User]
            }

            struct UsersAPI: Users, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func users() async throws -> [User] {
                    var req = builder(method: "GET", path: "/users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "users", method: "GET", pathTemplate: "/users")
                    let res = try await self.provider.request(&req)
                    try res.validate(errorType: APIErrorPayload.self, using: req.responseBodyDecoder)
                    return try res.decode([User].self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testPapyrusResponseReturnWarnsErrorBodyIgnored() {
        // PapyrusResponse endpoints skip validation, so a function-level
        // @ErrorBody cannot apply — warning, and the expansion is unchanged.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Users {
                @ErrorBody(APIErrorPayload.self)
                @GET("/users")
                func users() async throws -> PapyrusResponse
            }
            """
        } diagnostics: {
            """
            @API
            protocol Users {
                @ErrorBody(APIErrorPayload.self)
                ┬───────────────────────────────
                ╰─ ⚠️ '@ErrorBody' has no effect on endpoints returning PapyrusResponse — the raw response is returned without validation. Call validate(errorType:using:) on the response yourself.
                @GET("/users")
                func users() async throws -> PapyrusResponse
            }
            """
        } expansion: {
            """
            protocol Users {
                @ErrorBody(APIErrorPayload.self)
                @GET("/users")
                func users() async throws -> PapyrusResponse
            }

            struct UsersAPI: Users, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func users() async throws -> PapyrusResponse {
                    var req = builder(method: "GET", path: "/users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "users", method: "GET", pathTemplate: "/users")
                    return try await self.provider.request(&req)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testProtocolLevelSilentlyInapplicableToPapyrusResponseReturn() {
        // A protocol-level @ErrorBody serves the other endpoints; the raw
        // endpoint neither warns nor validates.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @ErrorBody(APIErrorPayload.self)
            protocol Users {
                @GET("/raw")
                func raw() async throws -> PapyrusResponse

                @GET("/users")
                func users() async throws -> [User]
            }
            """
        } expansion: {
            """
            @ErrorBody(APIErrorPayload.self)
            protocol Users {
                @GET("/raw")
                func raw() async throws -> PapyrusResponse

                @GET("/users")
                func users() async throws -> [User]
            }

            struct UsersAPI: Users, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func raw() async throws -> PapyrusResponse {
                    var req = builder(method: "GET", path: "/raw")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "raw", method: "GET", pathTemplate: "/raw")
                    return try await self.provider.request(&req)
                }

                nonisolated func users() async throws -> [User] {
                    var req = builder(method: "GET", path: "/users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Users", functionName: "users", method: "GET", pathTemplate: "/users")
                    let res = try await self.provider.request(&req)
                    try res.validate(errorType: APIErrorPayload.self, using: req.responseBodyDecoder)
                    return try res.decode([User].self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }
}
