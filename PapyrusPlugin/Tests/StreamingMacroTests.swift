import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// F-03: the `StreamingResponse` return type triggers the streaming path
/// (decision 4 — no separate attribute).
final class StreamingMacroTests: XCTestCase {

    func testStreamingReturnRoutesThroughProviderStream() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @GET("/big-file")
                func download(id: Path<String>) async throws -> StreamingResponse
            }
            """
        } expansion: {
            """
            protocol Files {
                @GET("/big-file")
                func download(id: Path<String>) async throws -> StreamingResponse
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func download(id: Path<String>) async throws -> StreamingResponse {
                    var req = builder(method: "GET", path: "/big-file")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "download", method: "GET", pathTemplate: "/big-file")
                    req.addParameter("id", value: id)
                    return try await self.provider.stream(&req)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testNamespacedSpellingAndMockPassthrough() {
        assertMacro(["API": APIMacro.self, "Mock": MockMacro.self]) {
            """
            @API
            @Mock
            protocol Files {
                @POST("/chat")
                func chat(prompt: Field<String>) async throws -> Papyrus.StreamingResponse
            }
            """
        } expansion: {
            """
            protocol Files {
                @POST("/chat")
                func chat(prompt: Field<String>) async throws -> Papyrus.StreamingResponse
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func chat(prompt: Field<String>) async throws -> Papyrus.StreamingResponse {
                    var req = builder(method: "POST", path: "/chat")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "chat", method: "POST", pathTemplate: "/chat")
                    try req.addField("prompt", value: prompt)
                    return try await self.provider.stream(&req)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }

            final class FilesMock: Files, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated func chat(prompt: Field<String>) async throws -> Papyrus.StreamingResponse {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["chat"] as? @Sendable (Field<String>) async throws -> Papyrus.StreamingResponse
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(prompt)
                }

                nonisolated func mockChat(mock: @escaping @Sendable (Field<String>) async throws -> Papyrus.StreamingResponse) {
                    mocks.withLock { resource in
                        resource["chat"] = mock
                    }
                }
            }
            """
        }
    }

    func testFunctionLevelErrorBodyOnStreamingWarns() {
        // Streaming endpoints skip validate, so @ErrorBody can't apply —
        // same errorBodyIgnored id as the PapyrusResponse case, streaming
        // wording.
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Files {
                @ErrorBody(APIErrorPayload.self)
                @GET("/big-file")
                func download() async throws -> StreamingResponse
            }
            """
        } diagnostics: {
            """
            @API
            protocol Files {
                @ErrorBody(APIErrorPayload.self)
                ┬───────────────────────────────
                ╰─ ⚠️ '@ErrorBody' has no effect on streaming endpoints — the head is returned without validation. Call validate(errorType:using:) on the StreamingResponse yourself.
                @GET("/big-file")
                func download() async throws -> StreamingResponse
            }
            """
        } expansion: {
            """
            protocol Files {
                @ErrorBody(APIErrorPayload.self)
                @GET("/big-file")
                func download() async throws -> StreamingResponse
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func download() async throws -> StreamingResponse {
                    var req = builder(method: "GET", path: "/big-file")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "download", method: "GET", pathTemplate: "/big-file")
                    return try await self.provider.stream(&req)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testProtocolLevelErrorBodySilentlySkipsStreamingEndpoint() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            @ErrorBody(APIErrorPayload.self)
            protocol Files {
                @GET("/big-file")
                func download() async throws -> StreamingResponse

                @GET("/meta")
                func meta() async throws -> String
            }
            """
        } expansion: {
            """
            @ErrorBody(APIErrorPayload.self)
            protocol Files {
                @GET("/big-file")
                func download() async throws -> StreamingResponse

                @GET("/meta")
                func meta() async throws -> String
            }

            struct FilesAPI: Files, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func download() async throws -> StreamingResponse {
                    var req = builder(method: "GET", path: "/big-file")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "download", method: "GET", pathTemplate: "/big-file")
                    return try await self.provider.stream(&req)
                }

                nonisolated func meta() async throws -> String {
                    var req = builder(method: "GET", path: "/meta")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Files", functionName: "meta", method: "GET", pathTemplate: "/meta")
                    let res = try await self.provider.request(&req)
                    try res.validate(errorType: APIErrorPayload.self, using: req.responseBodyDecoder)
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
