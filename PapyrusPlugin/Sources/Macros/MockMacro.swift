import SwiftSyntax
import SwiftSyntaxMacros

public struct MockMacro: PeerMacro {
    public static func expansion(
        of attribute: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try [
            API.parse(declaration)
                .mockImplementation(suffix: attribute.normalizedName, in: context)
                .declSyntax()
        ]
    }
}

extension API {
    /// Mocks store registered implementations as closures keyed by function
    /// name, and Swift has no closure values of generic function type — so a
    /// generic requirement cannot be mocked this way. Diagnosed as an error
    /// here, in @Mock's expansion path only, instead of generating code that
    /// cannot compile; @API on the same protocol keeps working (generic
    /// endpoints are supported there, MC-C4).
    fileprivate func validateMockable() throws {
        let genericClauses = endpoints.compactMap(\.genericParameterClause)
        guard genericClauses.isEmpty else {
            throw PapyrusDiagnostic.error(
                "@Mock does not support generic functions: mocks are stored as closures, and Swift has no closure values of generic function type.",
                id: "genericMockUnsupported",
                at: genericClauses
            )
        }
    }

    fileprivate func mockImplementation(
        suffix: String,
        in context: some MacroExpansionContext
    ) throws -> Declaration {
        try validateMockable()
        // Protocol-level Swift attributes propagate onto the generated type
        // (MC-C9), exactly like APIMacro's struct.
        let typeAttributes = swiftAttributes.preserved(diagnosing: context)
        // Conservative handling of an isolated protocol (`@MainActor
        // protocol`): the isolation attribute is preserved on the generated
        // class, and every member-level `nonisolated` below is suppressed —
        // emitting both on one type would conflict.
        let isolatedType = swiftAttributes.suppressesNonisolated

        // `Sendable` + member-level `nonisolated` let the generated mock be
        // constructed, stored (e.g. in an actor), and called from any
        // isolation domain — including clients compiled with an `@MainActor`
        // protocol or SE-0466 default MainActor isolation. Plain `Sendable`
        // typechecks because both stored properties are Sendable `let`s:
        // registered mocks are `@Sendable` closures kept in a
        // `ResourceMutex` whose resource type is `[String: any Sendable]`.
        return Declaration("final class \(name)\(suffix): \(name), Sendable") {
            "private let notMockedError: any Error"
            "private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])"

            Declaration("init(notMockedError: any Error = PapyrusError(\"Not mocked\"))") {
                "self.notMockedError = notMockedError"
            }
            .access(access)
            .nonisolated(!isolatedType)

            for endpoint in endpoints {
                // The witness function follows APIMacro's preservation rule:
                // it carries every preserved attribute and loses
                // `nonisolated` when one of them may isolate it.
                endpoint.mockFunction()
                    .access(access)
                    .nonisolated(!isolatedType && !endpoint.swiftAttributes.suppressesNonisolated)
                    .attributes(endpoint.swiftAttributes.preserved(diagnosing: context))

                // The registration helper is not a witness: it only carries
                // the known-safe attributes (its signature references the
                // same possibly-@available-gated types) and stays
                // `nonisolated` so mocks can be registered from any
                // isolation domain.
                endpoint.mockerFunction()
                    .access(access)
                    .nonisolated(!isolatedType)
                    .attributes(endpoint.swiftAttributes.knownSafeTexts)
            }
        }
        .access(access)
        .attributes(typeAttributes)
    }
}

extension API.Endpoint {
    fileprivate func mockFunction() -> Declaration {
        Declaration("func \(name)\(functionSignature)") {
            // Fetch the mock closure under a synchronous lock, then invoke it
            // outside the lock. Awaiting while holding the pthread mutex is
            // undefined behavior: after a suspension point the unlock can
            // happen on a different thread.
            Declaration("let mocker = mocks.withLock", "resource") {
                "resource[\(name.inQuotes)] as? \(mockClosureType)"
            }

            Declaration("guard let mocker else") {
                "throw notMockedError"
            }

            let arguments = parameters.map(\.name).joined(separator: ", ")
            "return try await mocker(\(arguments))"
        }
    }

    fileprivate func mockerFunction() -> Declaration {
        Declaration("func mock\(name.capitalizeFirst)(mock: @escaping \(mockClosureType))") {
            Declaration("mocks.withLock", "resource") {
                "resource[\(name.inQuotes)] = mock"
            }
        }
    }

    /// `@Sendable` so registered mocks may be stored as `any Sendable` and
    /// invoked from any isolation domain / concurrent task.
    private var mockClosureType: String {
        let parameterTypes = parameters.map(\.type).joined(separator: ", ")
        let returnType = responseType ?? "Void"
        return "@Sendable (\(parameterTypes)) async throws -> \(returnType)"
    }
}
