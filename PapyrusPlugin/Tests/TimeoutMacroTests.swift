import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// F-07 `@Timeout`: per-endpoint timeouts via `req.timeout`.
final class TimeoutMacroTests: XCTestCase {

    func testFunctionLevelTimeout() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @Timeout(120)
                @GET("/big-file")
                func big() async throws -> String
            }
            """
        } expansion: {
            """
            protocol Files {
                @Timeout(120)
                @GET("/big-file")
                func big() async throws -> String
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func big() async throws -> String {
                    var req = builder(method: "GET", path: "/big-file")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "big", method: "GET", pathTemplate: "/big-file")
                    req.timeout = 120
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

    func testProtocolLevelTimeoutInBuilder() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @Timeout(30)
            protocol Files {
                @GET("/ping")
                func ping() async throws
            }
            """
        } expansion: {
            """
            @Timeout(30)
            protocol Files {
                @GET("/ping")
                func ping() async throws
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func ping() async throws {
                    var req = builder(method: "GET", path: "/ping")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "ping", method: "GET", pathTemplate: "/ping")
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    var req = provider.newBuilder(method: method, path: path)
                    req.timeout = 30
                    return req
                }
            }
            """
        }
    }

    func testFunctionLevelOverridesProtocolLevel() {
        // The builder() assigns the protocol-level value first; the
        // function-level statement assigns later and wins.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @Timeout(30)
            protocol Files {
                @Timeout(120)
                @GET("/big-file")
                func big() async throws
            }
            """
        } expansion: {
            """
            @Timeout(30)
            protocol Files {
                @Timeout(120)
                @GET("/big-file")
                func big() async throws
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func big() async throws {
                    var req = builder(method: "GET", path: "/big-file")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "big", method: "GET", pathTemplate: "/big-file")
                    req.timeout = 120
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    var req = provider.newBuilder(method: method, path: path)
                    req.timeout = 30
                    return req
                }
            }
            """
        }
    }

    func testNonLiteralArgumentPreserved() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @Timeout(Config.slow)
                @GET("/slow")
                func slow() async throws
            }
            """
        } expansion: {
            """
            protocol Files {
                @Timeout(Config.slow)
                @GET("/slow")
                func slow() async throws
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func slow() async throws {
                    var req = builder(method: "GET", path: "/slow")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "slow", method: "GET", pathTemplate: "/slow")
                    req.timeout = Config.slow
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testNegativeLiteralWarns() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @Timeout(-5)
                @GET("/oops")
                func oops() async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Files {
                @Timeout(-5)
                ┬───────────
                ╰─ ⚠️ '@Timeout(-5)' is negative and will time out immediately.
                @GET("/oops")
                func oops() async throws
            }
            """
        } expansion: {
            """
            protocol Files {
                @Timeout(-5)
                @GET("/oops")
                func oops() async throws
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func oops() async throws {
                    var req = builder(method: "GET", path: "/oops")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "oops", method: "GET", pathTemplate: "/oops")
                    req.timeout = -5
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }
}
