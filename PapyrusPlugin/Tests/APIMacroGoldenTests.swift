import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// Characterization ("golden") tests pinning the CURRENT expansion output of
/// `APIMacro`. These exist so upcoming refactors (attribute preservation,
/// diagnostics migration, nonisolated codegen) cannot silently change the
/// generated code — any diff here must be an intentional decision.
final class APIMacroGoldenTests: XCTestCase {

    // MARK: - Parameter kinds (typed wrappers)

    func testPathParameter() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol PathService {
                @GET("users/:id")
                func user(id: Path<String>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol PathService {
                @GET("users/:id")
                func user(id: Path<String>) async throws -> String
            }

            struct PathServiceAPI: PathService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func user(id: Path<String>) async throws -> String {
                    var req = builder(method: "GET", path: "users/:id")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "PathService", functionName: "user", method: "GET", pathTemplate: "users/:id")
                    req.addParameter("id", value: id)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testQueryParameter() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol QueryService {
                @GET("users")
                func search(limit: Query<Int>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol QueryService {
                @GET("users")
                func search(limit: Query<Int>) async throws -> String
            }

            struct QueryServiceAPI: QueryService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func search(limit: Query<Int>) async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "QueryService", functionName: "search", method: "GET", pathTemplate: "users")
                    req.addQuery("limit", value: limit)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testHeaderParameter() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol HeaderService {
                @GET("users")
                func list(token: Header<String>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol HeaderService {
                @GET("users")
                func list(token: Header<String>) async throws -> String
            }

            struct HeaderServiceAPI: HeaderService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list(token: Header<String>) async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "HeaderService", functionName: "list", method: "GET", pathTemplate: "users")
                    try req.addHeader("token", value: token, convertToHeaderCase: true)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testFieldParameter() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol FieldService {
                @POST("users")
                func create(name: Field<String>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol FieldService {
                @POST("users")
                func create(name: Field<String>) async throws -> String
            }

            struct FieldServiceAPI: FieldService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func create(name: Field<String>) async throws -> String {
                    var req = builder(method: "POST", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "FieldService", functionName: "create", method: "POST", pathTemplate: "users")
                    try req.addField("name", value: name)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testBodyParameter() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol BodyService {
                @POST("users")
                func create(user: Body<UserBody>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol BodyService {
                @POST("users")
                func create(user: Body<UserBody>) async throws -> String
            }

            struct BodyServiceAPI: BodyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func create(user: Body<UserBody>) async throws -> String {
                    var req = builder(method: "POST", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "BodyService", functionName: "create", method: "POST", pathTemplate: "users")
                    try req.setBody(user)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testMixedParameterKindsInOneEndpoint() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol MixedService {
                @POST("users/:id/posts")
                func post(id: Path<Int>, draft: Query<Bool>, token: Header<String>, content: Body<PostBody>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol MixedService {
                @POST("users/:id/posts")
                func post(id: Path<Int>, draft: Query<Bool>, token: Header<String>, content: Body<PostBody>) async throws -> String
            }

            struct MixedServiceAPI: MixedService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func post(id: Path<Int>, draft: Query<Bool>, token: Header<String>, content: Body<PostBody>) async throws -> String {
                    var req = builder(method: "POST", path: "users/:id/posts")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MixedService", functionName: "post", method: "POST", pathTemplate: "users/:id/posts")
                    req.addParameter("id", value: id)
                    req.addQuery("draft", value: draft)
                    try req.addHeader("token", value: token, convertToHeaderCase: true)
                    try req.setBody(content)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    // MARK: - Function-level endpoint attributes

    func testFunctionLevelHeaders() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol HeadersService {
                @Headers(["X-Custom": "Value"])
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol HeadersService {
                @Headers(["X-Custom": "Value"])
                @GET("users")
                func list() async throws -> String
            }

            struct HeadersServiceAPI: HeadersService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "HeadersService", functionName: "list", method: "GET", pathTemplate: "users")
                    try req.addHeaders(["X-Custom": "Value"])
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testFunctionLevelJSON() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol JSONService {
                @JSON
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol JSONService {
                @JSON
                @GET("users")
                func list() async throws -> String
            }

            struct JSONServiceAPI: JSONService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "JSONService", functionName: "list", method: "GET", pathTemplate: "users")
                    req.requestBodyEncoder = .json(JSONEncoder())
                    req.responseBodyDecoder = .json(JSONDecoder())
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testFunctionLevelJSONEncoderDecoder() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol JSONCoderService {
                @JSON(encoder: myEncoder, decoder: myDecoder)
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol JSONCoderService {
                @JSON(encoder: myEncoder, decoder: myDecoder)
                @GET("users")
                func list() async throws -> String
            }

            struct JSONCoderServiceAPI: JSONCoderService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "JSONCoderService", functionName: "list", method: "GET", pathTemplate: "users")
                    req.requestBodyEncoder = .json(myEncoder)
                    req.responseBodyDecoder = .json(myDecoder)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testFunctionLevelURLForm() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol URLFormService {
                @URLForm
                @POST("users")
                func create(name: String) async throws
            }
            """
        } expansion: {
            """
            protocol URLFormService {
                @URLForm
                @POST("users")
                func create(name: String) async throws
            }

            struct URLFormServiceAPI: URLFormService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func create(name: String) async throws {
                    var req = builder(method: "POST", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "URLFormService", functionName: "create", method: "POST", pathTemplate: "users")
                    req.requestBodyEncoder = .urlForm(URLEncodedFormEncoder())
                    try req.addField("name", value: name)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testFunctionLevelMultipart() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol MultipartService {
                @Multipart
                @POST("uploads")
                func upload(file: Part) async throws
            }
            """
        } expansion: {
            """
            protocol MultipartService {
                @Multipart
                @POST("uploads")
                func upload(file: Part) async throws
            }

            struct MultipartServiceAPI: MultipartService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func upload(file: Part) async throws {
                    var req = builder(method: "POST", path: "uploads")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MultipartService", functionName: "upload", method: "POST", pathTemplate: "uploads")
                    req.requestBodyEncoder = .multipart(MultipartEncoder())
                    try req.addField("file", value: file)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testFunctionLevelKeyMapping() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol KeyMappingService {
                @KeyMapping(.snakeCase)
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol KeyMappingService {
                @KeyMapping(.snakeCase)
                @GET("users")
                func list() async throws -> String
            }

            struct KeyMappingServiceAPI: KeyMappingService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "KeyMappingService", functionName: "list", method: "GET", pathTemplate: "users")
                    req.keyMapping = .snakeCase
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testFunctionLevelAuthorization() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol AuthorizationService {
                @Authorization(.bearer("token"))
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol AuthorizationService {
                @Authorization(.bearer("token"))
                @GET("users")
                func list() async throws -> String
            }

            struct AuthorizationServiceAPI: AuthorizationService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "AuthorizationService", functionName: "list", method: "GET", pathTemplate: "users")
                    req.addAuthorization(.bearer("token"))
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    // MARK: - Protocol-level attributes & precedence

    func testProtocolLevelAttributesApplyToEveryEndpoint() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @Headers(["X-Custom": "Value"])
            @Authorization(.bearer("token"))
            protocol SharedAttributesService {
                @GET("users")
                func list() async throws -> String

                @POST("users")
                func create(name: String) async throws
            }
            """
        } expansion: {
            """
            @Headers(["X-Custom": "Value"])
            @Authorization(.bearer("token"))
            protocol SharedAttributesService {
                @GET("users")
                func list() async throws -> String

                @POST("users")
                func create(name: String) async throws
            }

            struct SharedAttributesServiceAPI: SharedAttributesService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = try builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "SharedAttributesService", functionName: "list", method: "GET", pathTemplate: "users")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated func create(name: String) async throws {
                    var req = try builder(method: "POST", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "SharedAttributesService", functionName: "create", method: "POST", pathTemplate: "users")
                    try req.addField("name", value: name)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) throws -> Papyrus.RequestBuilder {
                    var req = provider.newBuilder(method: method, path: path)
                    try req.addHeaders(["X-Custom": "Value"])
                    req.addAuthorization(.bearer("token"))
                    return req
                }
            }
            """
        }
    }

    func testProtocolAndFunctionLevelAttributePrecedence() {
        // Protocol-level attributes are applied in `builder`; function-level
        // attributes are re-applied inside the endpoint after the builder call,
        // so they win by executing last.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @JSON
            @KeyMapping(.snakeCase)
            protocol PrecedenceService {
                @URLForm
                @KeyMapping(.useDefaultKeys)
                @POST("users")
                func create(name: String) async throws

                @POST("posts")
                func post(title: String) async throws
            }
            """
        } expansion: {
            """
            @JSON
            @KeyMapping(.snakeCase)
            protocol PrecedenceService {
                @URLForm
                @KeyMapping(.useDefaultKeys)
                @POST("users")
                func create(name: String) async throws

                @POST("posts")
                func post(title: String) async throws
            }

            struct PrecedenceServiceAPI: PrecedenceService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func create(name: String) async throws {
                    var req = builder(method: "POST", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "PrecedenceService", functionName: "create", method: "POST", pathTemplate: "users")
                    req.requestBodyEncoder = .urlForm(URLEncodedFormEncoder())
                    req.keyMapping = .useDefaultKeys
                    try req.addField("name", value: name)
                    try await self.provider.request(&req).validate()
                }

                nonisolated func post(title: String) async throws {
                    var req = builder(method: "POST", path: "posts")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "PrecedenceService", functionName: "post", method: "POST", pathTemplate: "posts")
                    try req.addField("title", value: title)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    var req = provider.newBuilder(method: method, path: path)
                    req.requestBodyEncoder = .json(JSONEncoder())
                    req.responseBodyDecoder = .json(JSONDecoder())
                    req.keyMapping = .snakeCase
                    return req
                }
            }
            """
        }
    }

    // MARK: - Return types

    func testReturnTypes() {
        // NOTE: current behavior — endpoints returning `PapyrusResponse` skip
        // `res.validate()` entirely and return the raw response, unlike every
        // other return type. Pinned as-is.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol ReturnService {
                @GET("none")
                func none() async throws

                @GET("void")
                func void() async throws -> Void

                @GET("raw")
                func raw() async throws -> PapyrusResponse

                @GET("decodable")
                func decodable() async throws -> User

                @GET("optional")
                func optional() async throws -> User?
            }
            """
        } expansion: {
            """
            protocol ReturnService {
                @GET("none")
                func none() async throws

                @GET("void")
                func void() async throws -> Void

                @GET("raw")
                func raw() async throws -> PapyrusResponse

                @GET("decodable")
                func decodable() async throws -> User

                @GET("optional")
                func optional() async throws -> User?
            }

            struct ReturnServiceAPI: ReturnService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func none() async throws {
                    var req = builder(method: "GET", path: "none")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "ReturnService", functionName: "none", method: "GET", pathTemplate: "none")
                    try await self.provider.request(&req).validate()
                }

                nonisolated func void() async throws -> Void {
                    var req = builder(method: "GET", path: "void")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "ReturnService", functionName: "void", method: "GET", pathTemplate: "void")
                    try await self.provider.request(&req).validate()
                }

                nonisolated func raw() async throws -> PapyrusResponse {
                    var req = builder(method: "GET", path: "raw")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "ReturnService", functionName: "raw", method: "GET", pathTemplate: "raw")
                    return try await self.provider.request(&req)
                }

                nonisolated func decodable() async throws -> User {
                    var req = builder(method: "GET", path: "decodable")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "ReturnService", functionName: "decodable", method: "GET", pathTemplate: "decodable")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(User.self, using: req.responseBodyDecoder)
                }

                nonisolated func optional() async throws -> User? {
                    var req = builder(method: "GET", path: "optional")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "ReturnService", functionName: "optional", method: "GET", pathTemplate: "optional")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(User?.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    // MARK: - Access levels

    func testPublicProtocol() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            public protocol PublicService {
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            public protocol PublicService {
                @GET("users")
                func list() async throws -> String
            }

            public struct PublicServiceAPI: PublicService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated public init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated public func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "PublicService", functionName: "list", method: "GET", pathTemplate: "users")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testExplicitInternalProtocol() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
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

            internal struct InternalServiceAPI: InternalService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated internal init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated internal func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "InternalService", functionName: "list", method: "GET", pathTemplate: "users")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    // MARK: - Preserved Swift attributes on generated functions

    func testPreservedMainActor() {
        // A preserved isolation attribute (@MainActor) must suppress the
        // member-level `nonisolated` — combining both is a compile error.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol MainActorService {
                @MainActor
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol MainActorService {
                @MainActor
                @GET("users")
                func list() async throws -> String
            }

            struct MainActorServiceAPI: MainActorService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                @MainActor func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MainActorService", functionName: "list", method: "GET", pathTemplate: "users")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testPreservedUnknownAttribute() {
        // NOTE: an unknown attribute could be a custom global actor, so it
        // conservatively suppresses `nonisolated` as well (knowingly
        // imperfect pending proper attribute classification).
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol UnknownAttributeService {
                @Foo
                @GET("users")
                func list() async throws -> String
            }
            """
        } expansion: {
            """
            protocol UnknownAttributeService {
                @Foo
                @GET("users")
                func list() async throws -> String
            }

            struct UnknownAttributeServiceAPI: UnknownAttributeService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                @Foo func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "UnknownAttributeService", functionName: "list", method: "GET", pathTemplate: "users")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    // MARK: - Protocol-level Swift attributes (MC-C9)

    func testProtocolLevelAvailablePropagates() {
        // A protocol-only `@available` must be re-emitted on the generated
        // struct — a less-available witness type does not compile.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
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

            @available(iOS 15.0, *) struct AvailableServiceAPI: AvailableService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "AvailableService", functionName: "list", method: "GET", pathTemplate: "users")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testProtocolLevelMainActorNotPropagated() {
        // A `@MainActor protocol` must NOT isolate the generated struct:
        // every endpoint is `async throws`, and a `nonisolated` async member
        // legally witnesses a `@MainActor` async requirement — so the struct
        // stays nonisolated and remains constructible and callable from any
        // isolation domain (verified C3-2 acceptance scenario (a)).
        assertMacro(["API": APIMacro.self]) {
            """
            @API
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

            struct IsolatedServiceAPI: IsolatedService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "IsolatedService", functionName: "list", method: "GET", pathTemplate: "users")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    // MARK: - `Papyrus.`-qualified spellings (MC-F1, MC-C5)

    func testQualifiedAttributeSpellings() {
        // `@Papyrus.GET` / `@Papyrus.HTTP` / `@Papyrus.Headers` /
        // `@Papyrus.KeyMapping` must behave exactly like their bare
        // spellings: consumed into the request and never preserved on the
        // generated function (a preserved Papyrus attribute would trigger
        // `error: recursive expansion of macro`).
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @Papyrus.KeyMapping(.snakeCase)
            protocol QualifiedService {
                @Papyrus.Headers(["X-Custom": "Value"])
                @Papyrus.GET("users")
                func list() async throws -> String

                @Papyrus.HTTP("/custom", method: "OPTIONS")
                func custom() async throws
            }
            """
        } expansion: {
            """
            @Papyrus.KeyMapping(.snakeCase)
            protocol QualifiedService {
                @Papyrus.Headers(["X-Custom": "Value"])
                @Papyrus.GET("users")
                func list() async throws -> String

                @Papyrus.HTTP("/custom", method: "OPTIONS")
                func custom() async throws
            }

            struct QualifiedServiceAPI: QualifiedService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "QualifiedService", functionName: "list", method: "GET", pathTemplate: "users")
                    try req.addHeaders(["X-Custom": "Value"])
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated func custom() async throws {
                    var req = builder(method: "OPTIONS", path: "/custom")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "QualifiedService", functionName: "custom", method: "OPTIONS", pathTemplate: "/custom")
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    var req = provider.newBuilder(method: method, path: path)
                    req.keyMapping = .snakeCase
                    return req
                }
            }
            """
        }
    }

    func testQualifiedParameterTypes() {
        // `Papyrus.Query<Int>` etc. must classify like their bare spellings
        // instead of falling through to `.field` (MC-C5). POST is used so
        // the method-based inference cannot mask a broken wrapper match. The
        // generated signature keeps the user's qualified spelling.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol QualifiedParameterService {
                @POST("users/:id")
                func update(id: Papyrus.Path<Int>, filter: Papyrus.Query<Bool>, token: Papyrus.Header<String>, name: Papyrus.Field<String>) async throws
            }
            """
        } expansion: {
            """
            protocol QualifiedParameterService {
                @POST("users/:id")
                func update(id: Papyrus.Path<Int>, filter: Papyrus.Query<Bool>, token: Papyrus.Header<String>, name: Papyrus.Field<String>) async throws
            }

            struct QualifiedParameterServiceAPI: QualifiedParameterService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func update(id: Papyrus.Path<Int>, filter: Papyrus.Query<Bool>, token: Papyrus.Header<String>, name: Papyrus.Field<String>) async throws {
                    var req = builder(method: "POST", path: "users/:id")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "QualifiedParameterService", functionName: "update", method: "POST", pathTemplate: "users/:id")
                    req.addParameter("id", value: id)
                    req.addQuery("filter", value: filter)
                    try req.addHeader("token", value: token, convertToHeaderCase: true)
                    try req.addField("name", value: name)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testQualifiedPapyrusResponseReturnType() {
        // `Papyrus.PapyrusResponse` must take the raw-response path exactly
        // like the bare `PapyrusResponse` spelling; the signature keeps the
        // qualified spelling.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol QualifiedReturnService {
                @GET("raw")
                func raw() async throws -> Papyrus.PapyrusResponse
            }
            """
        } expansion: {
            """
            protocol QualifiedReturnService {
                @GET("raw")
                func raw() async throws -> Papyrus.PapyrusResponse
            }

            struct QualifiedReturnServiceAPI: QualifiedReturnService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func raw() async throws -> Papyrus.PapyrusResponse {
                    var req = builder(method: "GET", path: "raw")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "QualifiedReturnService", functionName: "raw", method: "GET", pathTemplate: "raw")
                    return try await self.provider.request(&req)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    // MARK: - Supported protocol shapes (MC-C8)

    func testFunctionOnlyProtocolWithInheritanceExpandsCleanly() {
        // Protocol inheritance (`: Sendable`) is deliberately allowed with
        // no diagnostic — it is a recommended pattern, and inherited
        // protocols with extension-provided defaults work fine. Typealiases
        // are not requirements and are inherited by the generated type.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol CleanService: Sendable {
                typealias ID = String

                @GET("users/:id")
                func user(id: Path<String>) async throws -> String

                @POST("users")
                func create(name: String) async throws
            }
            """
        } expansion: {
            """
            protocol CleanService: Sendable {
                typealias ID = String

                @GET("users/:id")
                func user(id: Path<String>) async throws -> String

                @POST("users")
                func create(name: String) async throws
            }

            struct CleanServiceAPI: CleanService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func user(id: Path<String>) async throws -> String {
                    var req = builder(method: "GET", path: "users/:id")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "CleanService", functionName: "user", method: "GET", pathTemplate: "users/:id")
                    req.addParameter("id", value: id)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated func create(name: String) async throws {
                    var req = builder(method: "POST", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "CleanService", functionName: "create", method: "POST", pathTemplate: "users")
                    try req.addField("name", value: name)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    // MARK: - Generic functions (MC-C4)

    func testGenericReturn() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol GenericService {
                @GET("items")
                func get<T: Decodable>() async throws -> T
            }
            """
        } expansion: {
            """
            protocol GenericService {
                @GET("items")
                func get<T: Decodable>() async throws -> T
            }

            struct GenericServiceAPI: GenericService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func get<T: Decodable>() async throws -> T {
                    var req = builder(method: "GET", path: "items")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "GenericService", functionName: "get", method: "GET", pathTemplate: "items")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(T.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testGenericWhereClause() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol GenericService {
                @GET("items/:id")
                func get<T>(id: Path<String>) async throws -> T where T: Decodable & Sendable
            }
            """
        } expansion: {
            """
            protocol GenericService {
                @GET("items/:id")
                func get<T>(id: Path<String>) async throws -> T where T: Decodable & Sendable
            }

            struct GenericServiceAPI: GenericService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func get<T>(id: Path<String>) async throws -> T where T: Decodable & Sendable {
                    var req = builder(method: "GET", path: "items/:id")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "GenericService", functionName: "get", method: "GET", pathTemplate: "items/:id")
                    req.addParameter("id", value: id)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(T.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testGenericBodyParameter() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol GenericService {
                @POST("items")
                func create<T: Codable>(body: Body<T>) async throws
            }
            """
        } expansion: {
            """
            protocol GenericService {
                @POST("items")
                func create<T: Codable>(body: Body<T>) async throws
            }

            struct GenericServiceAPI: GenericService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func create<T: Codable>(body: Body<T>) async throws {
                    var req = builder(method: "POST", path: "items")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "GenericService", functionName: "create", method: "POST", pathTemplate: "items")
                    try req.setBody(body)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testPreservedAttributeStack() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol StackedService {
                @discardableResult
                @available(iOS 15.0, *)
                @MainActor
                @Foo
                @GET("users")
                func list() async throws -> Bool
            }
            """
        } expansion: {
            """
            protocol StackedService {
                @discardableResult
                @available(iOS 15.0, *)
                @MainActor
                @Foo
                @GET("users")
                func list() async throws -> Bool
            }

            struct StackedServiceAPI: StackedService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                @discardableResult @available(iOS 15.0, *) @MainActor @Foo func list() async throws -> Bool {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "StackedService", functionName: "list", method: "GET", pathTemplate: "users")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(Bool.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }
}
