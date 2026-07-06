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
    fileprivate func mockImplementation(
        suffix: String,
        in context: some MacroExpansionContext
    ) -> Declaration {
        // The mock currently drops every preserved attribute (pinned by a
        // golden test), but known-incompatible ones are dropped by *every*
        // macro and must never be dropped silently — warn here as well.
        for endpoint in endpoints {
            endpoint.swiftAttributes.diagnoseIncompatible(in: context)
        }

        // `Sendable` + member-level `nonisolated` let the generated mock be
        // constructed, stored (e.g. in an actor), and called from any
        // isolation domain — including clients compiled with an `@MainActor`
        // protocol or SE-0466 default MainActor isolation. Plain `Sendable`
        // typechecks because both stored properties are Sendable `let`s:
        // registered mocks are `@Sendable` closures kept in a
        // `ResourceMutex` whose resource type is `[String: any Sendable]`.
        //
        // Unlike APIMacro, no preserved-attribute check is needed here: the
        // mock drops source attributes entirely, so no isolation attribute
        // can conflict with `nonisolated`.
        return Declaration("final class \(name)\(suffix): \(name), Sendable") {
            "private let notMockedError: any Error"
            "private let mocks: Papyrus.ResourceMutex<[String: any Sendable]> = .init(resource: [:])"

            Declaration("init(notMockedError: any Error = PapyrusError(\"Not mocked\"))") {
                "self.notMockedError = notMockedError"
            }
            .access(access)
            .nonisolated()

            for endpoint in endpoints {
                endpoint.mockFunction().access(access).nonisolated()
                endpoint.mockerFunction().access(access).nonisolated()
            }
        }
        .access(access)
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
