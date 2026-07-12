import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// F-04 QueryMap/FieldMap/HeaderMap: call-time-keyed parameter maps.
final class ParamMapMacroTests: XCTestCase {

    func testAllThreeMapKindsEmitLoopsAndAddHeaders() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Search {
                @GET("/search")
                func search(q: Query<String>, filters: QueryMap<String>, headers: HeaderMap) async throws -> String

                @URLForm @POST("/submit")
                func submit(fields: FieldMap<String>) async throws
            }
            """
        } expansion: {
            """
            protocol Search {
                @GET("/search")
                func search(q: Query<String>, filters: QueryMap<String>, headers: HeaderMap) async throws -> String

                @URLForm @POST("/submit")
                func submit(fields: FieldMap<String>) async throws
            }

            struct SearchAPI: Search, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func search(q: Query<String>, filters: QueryMap<String>, headers: HeaderMap) async throws -> String {
                    var req = builder(method: "GET", path: "/search")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Search", functionName: "search", method: "GET", pathTemplate: "/search")
                    req.addQuery("q", value: q)
                    for (key, value) in filters {
                        req.addQuery(key, value: value, mapKey: false)
                    }
                    try req.addHeaders(headers)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode(String.self, using: req.responseBodyDecoder)
                }

                nonisolated func submit(fields: FieldMap<String>) async throws {
                    var req = builder(method: "POST", path: "/submit")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Search", functionName: "submit", method: "POST", pathTemplate: "/submit")
                    req.requestBodyEncoder = .urlForm(URLEncodedFormEncoder())
                    for (key, value) in fields {
                        try req.addField(key, value: value, mapKey: false)
                    }
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testNamespacedQueryMapNormalizes() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Search {
                @GET("/search")
                func search(filters: Papyrus.QueryMap<Int>) async throws
            }
            """
        } expansion: {
            """
            protocol Search {
                @GET("/search")
                func search(filters: Papyrus.QueryMap<Int>) async throws
            }

            struct SearchAPI: Search, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func search(filters: Papyrus.QueryMap<Int>) async throws {
                    var req = builder(method: "GET", path: "/search")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Search", functionName: "search", method: "GET", pathTemplate: "/search")
                    for (key, value) in filters {
                        req.addQuery(key, value: value, mapKey: false)
                    }
                    try await self.provider.request(&req).validate()
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    func testFieldMapExclusiveWithBody() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Search {
                @POST("/submit")
                func submit(body: Body<String>, fields: FieldMap<String>) async throws
            }
            """
        } diagnostics: {
            """
            @API
            protocol Search {
                @POST("/submit")
                func submit(body: Body<String>, fields: FieldMap<String>) async throws
                                                ┬───────────────────────
                                                ╰─ 🛑 Can't have Body and Field!
            }
            """
        }
    }

    func testMockPassesMapsThrough() {
        assertMacro(["Mock": MockMacro.self]) {
            """
            @Mock
            protocol Search {
                @GET("/search")
                func search(filters: QueryMap<String>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol Search {
                @GET("/search")
                func search(filters: QueryMap<String>) async throws -> String
            }

            final class SearchMock: Search, Sendable {
                private let notMockedError: any Error
                private let behavior: Papyrus.MockBehavior
                private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])

                nonisolated init(notMockedError: any Error = PapyrusError("Not mocked"), behavior: Papyrus.MockBehavior = .init()) {
                    self.notMockedError = notMockedError
                    self.behavior = behavior
                }

                nonisolated func search(filters: QueryMap<String>) async throws -> String {
                    try await behavior.simulate()
                    let mocker = mocks.withLock { resource in
                        resource["search"] as? @Sendable (QueryMap<String>) async throws -> String
                    }
                    guard let mocker else {
                        throw notMockedError
                    }
                    return try await mocker(filters)
                }

                nonisolated func mockSearch(mock: @escaping @Sendable (QueryMap<String>) async throws -> String) {
                    mocks.withLock { resource in
                        resource["search"] = mock
                    }
                }
            }
            """
        }
    }
}
