import SwiftSyntax
import SwiftSyntaxMacros

public struct APIMacro: PeerMacro {
    public static func expansion(
        of attribute: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try [
            API.parse(declaration)
                .liveImplementation(suffix: attribute.normalizedName, in: context)
                .declSyntax()
        ]
    }
}

extension API {
    /// `API.parse` stays pure (plain `throws`, no context threading);
    /// attribute classification is carried on the model, and the warnings it
    /// implies are emitted here, at expansion time, where the
    /// `MacroExpansionContext` lives.
    func liveImplementation(suffix: String, in context: some MacroExpansionContext) throws -> Declaration {
        // Protocol-level Swift attributes propagate onto the generated type
        // (MC-C9): a witness type that is less available than its protocol
        // does not compile.
        let typeAttributes = swiftAttributes.preserved(diagnosing: context)
        // Conservative handling of an isolated protocol (`@MainActor
        // protocol`): the isolation attribute is preserved on the generated
        // type, and every member-level `nonisolated` below is suppressed —
        // emitting both on one type would conflict. The un-isolated common
        // case keeps the member-level `nonisolated` scheme.
        let isolatedType = swiftAttributes.suppressesNonisolated

        // `Sendable` + member-level `nonisolated` let the generated struct be
        // constructed, stored (e.g. in an actor), and called from any
        // isolation domain — including clients compiled with an `@MainActor`
        // protocol or SE-0466 default MainActor isolation.
        return Declaration("struct \(name)\(suffix): \(name), Sendable") {

            // 0. provider reference & init

            "private let provider: Papyrus.Provider"

            Declaration("init(provider: Papyrus.Provider)") {
                "self.provider = provider"
            }
            .access(access)
            .nonisolated(!isolatedType)

            // 1. live endpoint implementations

            for endpoint in endpoints {
                endpoint.liveFunction()
                    .access(access)
                    .nonisolated(!isolatedType && !endpoint.swiftAttributes.suppressesNonisolated)
                    .attributes(endpoint.swiftAttributes.preserved(diagnosing: context))
            }

            // 2. builder used by all live endpoint functions

            Declaration("func builder(method: String, path: String) -> Papyrus.RequestBuilder") {
                if attributes.isEmpty {
                    "provider.newBuilder(method: method, path: path)"
                } else {
                    "var req = provider.newBuilder(method: method, path: path)"

                    for modifier in attributes {
                        modifier.builderStatement()
                    }

                    "return req"
                }
            }
            .private()
            .nonisolated(!isolatedType)
        }
        .access(access)
        .attributes(typeAttributes)
    }
}

extension API.Endpoint {
    func liveFunction() -> Declaration {
        Declaration("func \(name)\(functionSignature)") {
            
            // 0. create a request builder

            "var req = builder(method: \(method.inQuotes), path: \(path.inQuotes))"

            // 1. add function scope attributes

            for attribute in attributes {
                attribute.builderStatement()
            }

            // 2. add parameters

            for parameter in parameters {
                parameter.builderStatement()
            }

            // 3. handle the response and return

            // Matched on the `Papyrus.`-normalized spelling so
            // `Papyrus.PapyrusResponse` takes the raw-response path like
            // `PapyrusResponse`; the decode statement keeps the user's
            // original spelling.
            switch responseType?.strippingPapyrusNamespace {
            case .none, "Void":
                "try await self.provider.request(&req).validate()"
            case "PapyrusResponse":
                "return try await self.provider.request(&req)"
            case .some:
                "let res = try await self.provider.request(&req)"
                "try res.validate()"
                responseType.map { "return try res.decode(\($0).self, using: req.responseBodyDecoder)" }
            }
        }
    }
}

extension EndpointParameter {
    fileprivate func builderStatement() -> String {
        switch kind {
        case .body:
            "try req.setBody(\(name))"
        case .query:
            "req.addQuery(\(name.inQuotes), value: \(name))"
        case .header:
            "req.addHeader(\(name.inQuotes), value: \(name), convertToHeaderCase: true)"
        case .path:
            "req.addParameter(\(name.inQuotes), value: \(name))"
        case .field:
            "try req.addField(\(name.inQuotes), value: \(name))"
        }
    }
}

extension EndpointAttribute {
    fileprivate func builderStatement() -> String {
        switch self {
        case .json(let encoder, let decoder):
            """
            req.requestBodyEncoder = .json(\(encoder))
            req.responseBodyDecoder = .json(\(decoder))
            """
        case .urlForm(let encoder):
            "req.requestBodyEncoder = .urlForm(\(encoder))"
        case .multipart(let encoder):
            "req.requestBodyEncoder = .multipart(\(encoder))"
        case .converter(let encoder, let decoder):
            """
            req.requestBodyEncoder = \(encoder)
            req.responseBodyDecoder = \(decoder)
            """
        case .headers(let value):
            "req.addHeaders(\(value))"
        case .keyMapping(let value):
            "req.keyMapping = \(value)"
        case .authorization(value: let value):
            "req.addAuthorization(\(value))"
        }
    }
}
