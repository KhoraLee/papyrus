import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// F-01 dynamic URLs: path-less method attributes + `Url<T>` parameters.
final class DynamicURLMacroTests: XCTestCase {

    // MARK: - Goldens

    func testBareMethodAttributeWithUrlString() {
        // bare `@GET` parses with nil arguments — recognized as "no path".
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @GET
                func download(url: Url<String>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol Files {
                @GET
                func download(url: Url<String>) async throws -> String
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func download(url: Url<String>) async throws -> String {
                    var req = builder(method: "GET", path: "")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "download", method: "GET", pathTemplate: "")
                    req.setDynamicURL(url)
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

    func testParenthesizedMethodAttributeWithUrlURL() {
        // `@GET()` parses with an empty argument list — same as bare.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @GET()
                func download(url: Url<URL>, limit: Query<Int?>) async throws
            }
            """
        } expansion: {
            """
            protocol Files {
                @GET()
                func download(url: Url<URL>, limit: Query<Int?>) async throws
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func download(url: Url<URL>, limit: Query<Int?>) async throws {
                    var req = builder(method: "GET", path: "")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "download", method: "GET", pathTemplate: "")
                    req.setDynamicURL(url)
                    req.addQuery("limit", value: limit)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testNamespacedUrlParameter() {
        // `Papyrus.Url<String>` classifies exactly like `Url<String>` (C4).
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @GET
                func download(url: Papyrus.Url<String>) async throws
            }
            """
        } expansion: {
            """
            protocol Files {
                @GET
                func download(url: Papyrus.Url<String>) async throws
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func download(url: Papyrus.Url<String>) async throws {
                    var req = builder(method: "GET", path: "")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "download", method: "GET", pathTemplate: "")
                    req.setDynamicURL(url)
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testMockPassesUrlParameterThrough() {
        // Url parameters flow into the mock closure signature untouched.
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            protocol Files {
                @GET
                func download(url: Url<String>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol Files {
                @GET
                func download(url: Url<String>) async throws -> String
            }

            final class FilesMock: Files, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated func download(url: Url<String>) async throws -> String {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["download"] as? @Sendable (Url<String>) async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(url)
                }

                nonisolated func mockDownload(mock: @escaping @Sendable (Url<String>) async throws -> String) {
                    mocks.withLock { resource in
                        resource["download"] = mock
                    }
                }
            }
            """
        }
    }

    // MARK: - Diagnostics

    func testUrlWithDeclaredPathNotAllowed() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @GET("/files")
                func download(url: Url<String>) async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Files {
                @GET("/files")
                     ┬───────
                     ╰─ 🛑 A Url parameter provides the request URL, so the method attribute must not also declare a path. Use the path-less form, e.g. `@GET`.
                func download(url: Url<String>) async throws
            }
            """
        }
    }

    func testMultipleUrlsNotAllowed() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @GET
                func download(url: Url<String>, mirror: Url<String>) async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Files {
                @GET
                func download(url: Url<String>, mirror: Url<String>) async throws
                                                ┬──────────────────
                                                ╰─ 🛑 Only one Url parameter is allowed per endpoint.
            }
            """
        }
    }

    func testUrlWithPathParameterNotAllowed() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @GET
                func download(url: Url<String>, id: Path<String>) async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Files {
                @GET
                func download(url: Url<String>, id: Path<String>) async throws
                                                ┬───────────────
                                                ╰─ 🛑 Path parameters can't be combined with a Url parameter — the dynamic URL replaces the endpoint path entirely.
            }
            """
        }
    }

    func testUrlUnsupportedTypeDiagnosed() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @GET
                func download(url: Url<Int>) async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Files {
                @GET
                func download(url: Url<Int>) async throws
                                   ┬───────
                                   ╰─ 🛑 Url supports `String` and `Foundation.URL` values only; got `Int`.
            }
            """
        }
    }

    func testOptionalUrlDiagnosed() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @GET
                func download(url: Url<String?>) async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Files {
                @GET
                func download(url: Url<String?>) async throws
                                   ┬───────────
                                   ╰─ 🛑 A Url parameter can't be optional — the URL is a precondition of building the request.
            }
            """
        }
    }

    func testUrlWithoutMethodAttributeStillMissingMethodOrPath() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                func download(url: Url<String>) async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Files {
                func download(url: Url<String>) async throws
                     ┬───────
                     ╰─ 🛑 No method or path!
            }
            """
        }
    }
}
