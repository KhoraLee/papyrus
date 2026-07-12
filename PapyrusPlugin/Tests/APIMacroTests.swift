import MacroTesting
@testable
import PapyrusPlugin
import XCTest

final class APIMacroTests: XCTestCase {
    func testRequireProtocol() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            struct MyService {
            }
            """
        } diagnostics: {
            """
            @API
            struct MyService {
                   ┬────────
                   ╰─ 🛑 APIs must be protocols for now
            }
            """
        }
    }

    // MARK: - Unsupported protocol members (MC-C8)

    func testPropertyRequirementNotSupported() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                var name: String { get }

                @GET("/bar")
                func bar() async throws -> String
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                var name: String { get }
                ┬───────────────────────
                ╰─ 🛑 Papyrus protocols can only contain function requirements; property requirements are not supported.

                @GET("/bar")
                func bar() async throws -> String
            }
            """
        }
    }

    func testInitializerRequirementNotSupported() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                init(name: String)
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                init(name: String)
                ┬─────────────────
                ╰─ 🛑 Papyrus protocols can only contain function requirements; initializer requirements are not supported.
            }
            """
        }
    }

    func testSubscriptRequirementNotSupported() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                subscript(index: Int) -> String { get }
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                subscript(index: Int) -> String { get }
                ┬──────────────────────────────────────
                ╰─ 🛑 Papyrus protocols can only contain function requirements; subscript requirements are not supported.
            }
            """
        }
    }

    func testAssociatedTypeRequirementNotSupported() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                associatedtype ID: Codable
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                associatedtype ID: Codable
                ┬─────────────────────────
                ╰─ 🛑 Papyrus protocols can only contain function requirements; associatedtype requirements are not supported (Papyrus protocols cannot be generic).
            }
            """
        }
    }

    func testStaticFunctionRequirementNotSupported() {
        // Static functions are `FunctionDeclSyntax` too, so they used to
        // slip through parsing and generate an instance-method non-witness.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                @GET("/bar")
                static func bar() async throws -> String
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                @GET("/bar")
                static func bar() async throws -> String
                ┬─────
                ╰─ 🛑 Papyrus protocols can only contain function requirements; static function requirements are not supported.
            }
            """
        }
    }

    func testAllUnsupportedMembersDiagnosedAtOnce() {
        // Every unsupported member is reported in a single expansion pass,
        // not one-error-at-a-time.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                associatedtype ID
                var name: String { get }
                init(name: String)
                subscript(index: Int) -> String { get }

                @GET("/bar")
                func bar() async throws -> String
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                associatedtype ID
                ┬────────────────
                ╰─ 🛑 Papyrus protocols can only contain function requirements; associatedtype requirements are not supported (Papyrus protocols cannot be generic).
                var name: String { get }
                ┬───────────────────────
                ╰─ 🛑 Papyrus protocols can only contain function requirements; property requirements are not supported.
                init(name: String)
                ┬─────────────────
                ╰─ 🛑 Papyrus protocols can only contain function requirements; initializer requirements are not supported.
                subscript(index: Int) -> String { get }
                ┬──────────────────────────────────────
                ╰─ 🛑 Papyrus protocols can only contain function requirements; subscript requirements are not supported.

                @GET("/bar")
                func bar() async throws -> String
            }
            """
        }
    }

    func testMultipleHTTPMethodsNotAllowed() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                @GET("/bar")
                @POST("/bar")
                func bar() async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                @GET("/bar")
                @POST("/bar")
                ┬────────────
                ╰─ 🛑 Multiple HTTP methods are not allowed
                func bar() async throws
            }
            """
        }
    }

    func testAsyncThrowsRequired() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                @GET("/bar")
                func bar() throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                @GET("/bar")
                func bar() throws
                           ┬─────
                           ╰─ 🛑 Function signature must have `async throws`.
            }
            """
        }
    }

    func testTypedThrowsNotSupported() {
        // MC-C7: `async throws(MyError)` parses with a plain `throws`
        // specifier, so it used to pass the effects guard and silently
        // generate an untyped-`throws` non-witness.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                @GET("/bar")
                func bar() async throws(MyError) -> String
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                @GET("/bar")
                func bar() async throws(MyError) -> String
                                 ┬──────────────
                                 ╰─ 🛑 Typed throws is not supported: generated endpoints also throw Papyrus errors (e.g. `PapyrusError`), so the function must use untyped `async throws`.
            }
            """
        }
    }

    func testMissingMethodAndPath() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                func bar() async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                func bar() async throws
                     ┬──
                     ╰─ 🛑 No method or path!
            }
            """
        }
    }

    func testBodyAndFieldExclusive() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                @POST("/bar")
                func bar(body: Body<String>, field: Field<String>) async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                @POST("/bar")
                func bar(body: Body<String>, field: Field<String>) async throws
                                             ┬───────────────────
                                             ╰─ 🛑 Can't have Body and Field!
            }
            """
        }
    }

    func testMultipleBodiesNotAllowed() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                @POST("/bar")
                func bar(first: Body<String>, second: Body<Int>) async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                @POST("/bar")
                func bar(first: Body<String>, second: Body<Int>) async throws
                                              ┬────────────────
                                              ╰─ 🛑 Can only have one Body!
            }
            """
        }
    }

    func testIncompatibleAttributesDroppedWithWarning() {
        // Known-incompatible attributes are guaranteed not to compile on the
        // generated declaration (@objc: the generated type is a struct;
        // @inlinable: the body references the private `builder`). They are
        // dropped with a warning instead of silently generating broken code.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                @objc
                @inlinable
                @GET("/bar")
                func bar() async throws -> String
            }
            """
        } diagnostics: {
            """
            @API
            protocol Foo {
                @objc
                ┬────
                ╰─ ⚠️ '@objc' is dropped from the generated declaration: the generated type cannot be exposed to Objective-C
                @inlinable
                ┬─────────
                ╰─ ⚠️ '@inlinable' is dropped from the generated declaration: the generated body references private members
                @GET("/bar")
                func bar() async throws -> String
            }
            """
        } expansion: {
            """
            protocol Foo {
                @objc
                @inlinable
                @GET("/bar")
                func bar() async throws -> String
            }

            struct FooAPI: Foo, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func bar() async throws -> String {
                    var req = builder(method: "GET", path: "/bar")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Foo", functionName: "bar", method: "GET", pathTemplate: "/bar")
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

    func testUnknownProtocolAttributeDroppedWithWarning() {
        // A protocol-level attribute Papyrus does not recognize could be a
        // custom global actor. It is not propagated to the generated type —
        // the type's `nonisolated` async members legally witness isolated
        // async requirements, so it must stay nonisolated — but never
        // silently: the user is warned about the drop.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @Foo
            protocol UnknownService {
                @GET("users")
                func list() async throws -> String
            }
            """
        } diagnostics: {
            """
            @API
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

            struct UnknownServiceAPI: UnknownService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func list() async throws -> String {
                    var req = builder(method: "GET", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "UnknownService", functionName: "list", method: "GET", pathTemplate: "users")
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

    func testCustomHTTPMethod() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                @HTTP("/bar", method: "OPTIONS")
                func bar() async throws
            }
            """
        } expansion: {
            """
            protocol Foo {
                @HTTP("/bar", method: "OPTIONS")
                func bar() async throws
            }

            struct FooAPI: Foo, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func bar() async throws {
                    var req = builder(method: "OPTIONS", path: "/bar")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Foo", functionName: "bar", method: "OPTIONS", pathTemplate: "/bar")
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testVoidReturn() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Foo {
                @GET("/bar")
                func bar() async throws

                @GET("/baz")
                func baz() async throws -> Void
            }
            """
        } expansion: {
            """
            protocol Foo {
                @GET("/bar")
                func bar() async throws

                @GET("/baz")
                func baz() async throws -> Void
            }

            struct FooAPI: Foo, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func bar() async throws {
                    var req = builder(method: "GET", path: "/bar")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Foo", functionName: "bar", method: "GET", pathTemplate: "/bar")
                    try await self.provider.request(&req).validate()
                }

                nonisolated func baz() async throws -> Void {
                    var req = builder(method: "GET", path: "/baz")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Foo", functionName: "baz", method: "GET", pathTemplate: "/baz")
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }
  
    func testDiscardableResult() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            public protocol Foo {
                @discardableResult
                @GET("/bar")
                public func bar() async throws -> Bool

                @discardableResult
                @POST("/baz")
                public func baz() async throws -> String
            }
            """
      } expansion: {
            """
            public protocol Foo {
                @discardableResult
                @GET("/bar")
                public func bar() async throws -> Bool

                @discardableResult
                @POST("/baz")
                public func baz() async throws -> String
            }

            public struct FooAPI: Foo, Sendable {
                private let provider: Papyrus.Provider

                nonisolated public init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                @discardableResult nonisolated public func bar() async throws -> Bool {
                    var req = builder(method: "GET", path: "/bar")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Foo", functionName: "bar", method: "GET", pathTemplate: "/bar")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(Bool.self, using: req.responseBodyDecoder)
                }

                @discardableResult nonisolated public func baz() async throws -> String {
                    var req = builder(method: "POST", path: "/baz")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Foo", functionName: "baz", method: "POST", pathTemplate: "/baz")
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

    func testAvailable() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            public protocol Foo {
                @available(iOS 15.0, macOS 12.0, *)
                @GET("/bar")
                func bar() async throws -> String

                @available(iOS 16.0, *)
                @discardableResult
                @POST("/baz")
                func baz() async throws -> Int
            }
            """
        } expansion: {
            """
            public protocol Foo {
                @available(iOS 15.0, macOS 12.0, *)
                @GET("/bar")
                func bar() async throws -> String

                @available(iOS 16.0, *)
                @discardableResult
                @POST("/baz")
                func baz() async throws -> Int
            }

            public struct FooAPI: Foo, Sendable {
                private let provider: Papyrus.Provider

                nonisolated public init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                @available(iOS 15.0, macOS 12.0, *) nonisolated public func bar() async throws -> String {
                    var req = builder(method: "GET", path: "/bar")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Foo", functionName: "bar", method: "GET", pathTemplate: "/bar")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                @available(iOS 16.0, *) @discardableResult nonisolated public func baz() async throws -> Int {
                    var req = builder(method: "POST", path: "/baz")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Foo", functionName: "baz", method: "POST", pathTemplate: "/baz")
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(Int.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testJSONDecoderOnly() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @JSON(decoder: JSONDecoder())
            protocol MyService {
                @GET("some/path")
                func myQuery(id userId: String) async throws -> String
            }
            """
        } expansion: {
            """
            @JSON(decoder: JSONDecoder())
            protocol MyService {
                @GET("some/path")
                func myQuery(id userId: String) async throws -> String
            }

            struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func myQuery(id userId: String) async throws -> String {
                    var req = builder(method: "GET", path: "some/path")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "myQuery", method: "GET", pathTemplate: "some/path")
                    req.addQuery("userId", value: userId)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    var req = provider.newBuilder(method: method, path: path)
                    req.requestBodyEncoder = .json(JSONEncoder())
                    req.responseBodyDecoder = .json(JSONDecoder())
                    return req
                }
            }
            """
        }
    }

    func testGetInfersQuery() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol MyService {
                @GET("some/path")
                func myQuery(id userId: String) async throws -> String
            }
            """
        } expansion: {
            """
            protocol MyService {
                @GET("some/path")
                func myQuery(id userId: String) async throws -> String
            }

            struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func myQuery(id userId: String) async throws -> String {
                    var req = builder(method: "GET", path: "some/path")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "myQuery", method: "GET", pathTemplate: "some/path")
                    req.addQuery("userId", value: userId)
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

    func testGetExplicitField() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol MyService {
                @GET("some/path")
                func myQuery(id userId: Field<Int>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol MyService {
                @GET("some/path")
                func myQuery(id userId: Field<Int>) async throws -> String
            }

            struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func myQuery(id userId: Field<Int>) async throws -> String {
                    var req = builder(method: "GET", path: "some/path")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "myQuery", method: "GET", pathTemplate: "some/path")
                    try req.addField("userId", value: userId)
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

    func testQuery_GET() {
        assertMacro(["API": APIMacro.self]) {
            """
            enum Since: String, Codable {
                case one, two, three
            }
            @API
            protocol MyService {
                @GET("users/:userId")
                func getUser(userId: Path<String>, since: Query<Since>) async throws -> String
            }
            """
        } expansion: {
            """
            enum Since: String, Codable {
                case one, two, three
            }
            protocol MyService {
                @GET("users/:userId")
                func getUser(userId: Path<String>, since: Query<Since>) async throws -> String
            }

            struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func getUser(userId: Path<String>, since: Query<Since>) async throws -> String {
                    var req = builder(method: "GET", path: "users/:userId")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "getUser", method: "GET", pathTemplate: "users/:userId")
                    req.addParameter("userId", value: userId)
                    req.addQuery("since", value: since)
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

    func testQuery_POST() {
        assertMacro(["API": APIMacro.self]) {
            """
            enum Since: String, Codable {
                case one, two, three
            }

            @API
            protocol MyService {
                @POST("users/:userId")
                func getUser(userId: Path<String>, since: Query<Since>) async throws -> String
            }
            """
        } expansion: {
            """
            enum Since: String, Codable {
                case one, two, three
            }
            protocol MyService {
                @POST("users/:userId")
                func getUser(userId: Path<String>, since: Query<Since>) async throws -> String
            }

            struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func getUser(userId: Path<String>, since: Query<Since>) async throws -> String {
                    var req = builder(method: "POST", path: "users/:userId")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "getUser", method: "POST", pathTemplate: "users/:userId")
                    req.addParameter("userId", value: userId)
                    req.addQuery("since", value: since)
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

    func testJSON() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @KeyMapping(.snakeCase)
            @JSON(encoder: .foo, decoder: .bar)
            protocol MyService {
                @POST("users")
                func getUser() async throws
            }
            """
        } expansion: {
            """
            @KeyMapping(.snakeCase)
            @JSON(encoder: .foo, decoder: .bar)
            protocol MyService {
                @POST("users")
                func getUser() async throws
            }

            struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func getUser() async throws {
                    var req = builder(method: "POST", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "getUser", method: "POST", pathTemplate: "users")
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    var req = provider.newBuilder(method: method, path: path)
                    req.keyMapping = .snakeCase
                    req.requestBodyEncoder = .json(.foo)
                    req.responseBodyDecoder = .json(.bar)
                    return req
                }
            }
            """
        }
    }

    func testJSONMultiline() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @KeyMapping(.snakeCase)
            @JSON(
                encoder: .foo,
                decoder: .bar
            )
            protocol MyService {
                @POST("users")
                func getUser() async throws
            }
            """
        } expansion: {
            """
            @KeyMapping(.snakeCase)
            @JSON(
                encoder: .foo,
                decoder: .bar
            )
            protocol MyService {
                @POST("users")
                func getUser() async throws
            }

            struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func getUser() async throws {
                    var req = builder(method: "POST", path: "users")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "getUser", method: "POST", pathTemplate: "users")
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    var req = provider.newBuilder(method: method, path: path)
                    req.keyMapping = .snakeCase
                    req.requestBodyEncoder = .json(.foo)
                    req.responseBodyDecoder = .json(.bar)
                    return req
                }
            }
            """
        }
    }

    func testMultiplePaths() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol MyService {
                @GET("users/:foo/:bAr/{baz}/{zIp}")
                func getUser(foo: String, bAr: String, baz: Int, zIp: Int) async throws
            }
            """
        } expansion: {
            """
            protocol MyService {
                @GET("users/:foo/:bAr/{baz}/{zIp}")
                func getUser(foo: String, bAr: String, baz: Int, zIp: Int) async throws
            }

            struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func getUser(foo: String, bAr: String, baz: Int, zIp: Int) async throws {
                    var req = builder(method: "GET", path: "users/:foo/:bAr/{baz}/{zIp}")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "getUser", method: "GET", pathTemplate: "users/:foo/:bAr/{baz}/{zIp}")
                    req.addParameter("foo", value: foo)
                    req.addParameter("bAr", value: bAr)
                    req.addParameter("baz", value: baz)
                    req.addParameter("zIp", value: zIp)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testPathParameterWithLiteralSuffix() {
        // upstream #60: ":name.json" is the parameter `name` plus the
        // literal suffix ".json" — before the fix the whole segment was
        // treated as a parameter named "name.json", so `name` fell through
        // to query inference.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol MyService {
                @GET("/cask/:name.json")
                func cask(name: String) async throws -> String
            }
            """
        } expansion: {
            """
            protocol MyService {
                @GET("/cask/:name.json")
                func cask(name: String) async throws -> String
            }

            struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func cask(name: String) async throws -> String {
                    var req = builder(method: "GET", path: "/cask/:name.json")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "cask", method: "GET", pathTemplate: "/cask/:name.json")
                    req.addParameter("name", value: name)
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

    func testSameAccess() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            public protocol MyService {
                @GET("name")
                func getName() async throws -> String
            }
            """
        } expansion: {
            """
            public protocol MyService {
                @GET("name")
                func getName() async throws -> String
            }

            public struct MyServiceAPI: MyService, Sendable {
                private let provider: Papyrus.Provider

                nonisolated public init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated public func getName() async throws -> String {
                    var req = builder(method: "GET", path: "name")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "MyService", functionName: "getName", method: "GET", pathTemplate: "name")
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
}
