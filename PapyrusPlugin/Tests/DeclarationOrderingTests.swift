import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// Regression tests for the `Declaration` DSL's type-vs-function decision
/// (review finding F1).
///
/// `Declaration.isType` used to be inferred by raw substring matching on the
/// declaration text (`text.contains("class")`, `"struct"`, `"actor"`, ...).
/// A generated *function* whose signature merely contained a keyword
/// substring — a `classId` parameter ("class"), a `getInstructors` name
/// ("struct"), a `factorId` parameter ("actor") — was misclassified as a
/// *type*, so its body statements were sorted like type members (`let`/`var`
/// first). Concretely, `let res = try await self.provider.request(&req)` was
/// hoisted above `req.addQuery(...)`: the request was sent before the query
/// was added, silently producing a wrong request.
///
/// These goldens pin the CORRECT statement order (parameters added before the
/// request is sent) for each keyword-substring spelling.
final class DeclarationOrderingTests: XCTestCase {

    /// `classId` contains "class": the endpoint body must add the path
    /// parameter and the query BEFORE sending the request.
    func testClassSubstringInParameterName() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol ClassNotes {
                @GET("courses/:classId/notes")
                func notes(classId: Path<String>, page: Query<Int>) async throws -> [Note]
            }
            """
        } expansion: {
            """
            protocol ClassNotes {
                @GET("courses/:classId/notes")
                func notes(classId: Path<String>, page: Query<Int>) async throws -> [Note]
            }

            struct ClassNotesAPI: ClassNotes, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func notes(classId: Path<String>, page: Query<Int>) async throws -> [Note] {
                    var req = builder(method: "GET", path: "courses/:classId/notes")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "ClassNotes", functionName: "notes", method: "GET", pathTemplate: "courses/:classId/notes")
                    req.addParameter("classId", value: classId)
                    req.addQuery("page", value: page)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode([Note].self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    /// `getInstructors` contains "struct": the query must be added before the
    /// request is sent.
    func testStructSubstringInFunctionName() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol School {
                @GET("instructors")
                func getInstructors(limit: Query<Int>) async throws -> [String]
            }
            """
        } expansion: {
            """
            protocol School {
                @GET("instructors")
                func getInstructors(limit: Query<Int>) async throws -> [String]
            }

            struct SchoolAPI: School, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func getInstructors(limit: Query<Int>) async throws -> [String] {
                    var req = builder(method: "GET", path: "instructors")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "School", functionName: "getInstructors", method: "GET", pathTemplate: "instructors")
                    req.addQuery("limit", value: limit)
                    let res = try await self.provider.request(&req)
                    try res.validate()
                    return try res.decode([String].self, using: req.responseBodyDecoder)
                }

                nonisolated private func builder(method: String, path: String) -> Papyrus.RequestBuilder {
                    provider.newBuilder(method: method, path: path)
                }
            }
            """
        }
    }

    /// `factorId` contains "actor": the path parameter and query must be
    /// added before the request is sent.
    func testActorSubstringInParameterName() {
        assertMacro(["API": APIMacro.self]) {
            """
            @API
            protocol Auth {
                @GET("factors/:factorId")
                func factor(factorId: Path<String>, verbose: Query<Bool>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol Auth {
                @GET("factors/:factorId")
                func factor(factorId: Path<String>, verbose: Query<Bool>) async throws -> String
            }

            struct AuthAPI: Auth, Sendable {
                private let provider: Papyrus.Provider

                nonisolated init(provider: Papyrus.Provider) {
                    self.provider = provider
                }

                nonisolated func factor(factorId: Path<String>, verbose: Query<Bool>) async throws -> String {
                    var req = builder(method: "GET", path: "factors/:factorId")
                    req.endpoint = Papyrus.EndpointInfo(apiName: "Auth", functionName: "factor", method: "GET", pathTemplate: "factors/:factorId")
                    req.addParameter("factorId", value: factorId)
                    req.addQuery("verbose", value: verbose)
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
