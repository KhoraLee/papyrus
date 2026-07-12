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
        // Isolation-safe protocol-level Swift attributes propagate onto the
        // generated type (MC-C9): a witness type that is less available
        // than its protocol does not compile. Protocol-level *isolation*
        // (`@MainActor protocol`) is NOT mirrored onto the type and does
        // not suppress the members' `nonisolated`: a `nonisolated` async
        // member legally witnesses an isolated async requirement, so the
        // struct stays constructible and callable from any isolation
        // domain.
        let typeAttributes = swiftAttributes.preservedOnType(diagnosing: context)

        // F-07: a negative literal timeout is almost certainly a mistake.
        // Warning only, literals only — non-literal expressions can't be
        // judged at expansion time, and runtime semantics stay URLSession's
        // (never a hard error for a value the transport will interpret).
        for attribute in attributes + endpoints.flatMap(\.attributes) {
            if case .timeout(let seconds, let syntax) = attribute,
               let value = Double(seconds), value < 0 {
                context.diagnose(PapyrusDiagnostic.warning(
                    "'@Timeout(\(seconds))' is negative and will time out immediately.",
                    id: "timeoutNegative",
                    at: syntax
                ))
            }
        }

        // `Sendable` + member-level `nonisolated` let the generated struct be
        // constructed, stored (e.g. in an actor), and called from any
        // isolation domain — including clients compiled with an `@MainActor`
        // protocol or SE-0466 default MainActor isolation.
        return Declaration("struct \(name)\(suffix): \(name), Sendable", isType: true) {

            // 0. provider reference & init

            "private let provider: Papyrus.Provider"

            Declaration("init(provider: Papyrus.Provider)") {
                "self.provider = provider"
            }
            .access(access)
            .nonisolated()

            // Computed ahead of the endpoint loop: throwing statements
            // (`try req.addHeaders(...)` — invalid header names throw) make
            // the builder helper itself `throws`, and every call site then
            // needs `try`.
            let builderStatements = attributes.compactMap { $0.builderStatement() }
            let builderThrows = builderStatements.contains { $0.contains("try ") }

            // 1. live endpoint implementations

            for endpoint in endpoints {
                endpoint.liveFunction(
                    apiName: name,
                    errorBodyType: errorBodyType(for: endpoint, diagnosing: context),
                    builderThrows: builderThrows
                )
                .access(access)
                .nonisolated(!endpoint.swiftAttributes.suppressesNonisolated)
                .attributes(endpoint.swiftAttributes.preserved(diagnosing: context))
            }

            // 2. builder used by all live endpoint functions

            // Not every attribute emits a builder statement (`@ErrorBody`
            // changes response handling instead) — the mutable-builder shape
            // is only generated when at least one statement will follow, so
            // clients never see a "var was never mutated" warning.
            Declaration("func builder(method: String, path: String)\(builderThrows ? " throws" : "") -> Papyrus.RequestBuilder") {
                if builderStatements.isEmpty {
                    "provider.newBuilder(method: method, path: path)"
                } else {
                    "var req = provider.newBuilder(method: method, path: path)"
                    builderStatements
                    "return req"
                }
            }
            .private()
            .nonisolated()
        }
        .access(access)
        .attributes(typeAttributes)
    }
}

extension API {
    /// The `@ErrorBody` type in effect for `endpoint` — the function-level
    /// attribute overrides the protocol-level one (F-02). Endpoints
    /// returning `PapyrusResponse` or `StreamingResponse` (F-03) skip
    /// validation entirely, so an error body cannot apply: a
    /// function-level attribute there earns an `errorBodyIgnored` warning,
    /// a protocol-level one is silently inapplicable (it presumably serves
    /// the other endpoints).
    fileprivate func errorBodyType(
        for endpoint: API.Endpoint,
        diagnosing context: some MacroExpansionContext
    ) -> String? {
        let functionLevel = endpoint.attributes.errorBody
        let normalizedReturn = endpoint.responseType?.strippingPapyrusNamespace
        guard normalizedReturn != "PapyrusResponse", normalizedReturn != "StreamingResponse" else {
            if let functionLevel {
                let message = normalizedReturn == "PapyrusResponse"
                    ? "'@ErrorBody' has no effect on endpoints returning PapyrusResponse — the raw response is returned without validation. Call validate(errorType:using:) on the response yourself."
                    : "'@ErrorBody' has no effect on streaming endpoints — the head is returned without validation. Call validate(errorType:using:) on the StreamingResponse yourself."
                context.diagnose(PapyrusDiagnostic.warning(
                    message,
                    id: "errorBodyIgnored",
                    at: functionLevel.syntax
                ))
            }
            return nil
        }

        return (functionLevel ?? attributes.errorBody)?.type
    }
}

extension [EndpointAttribute] {
    fileprivate var errorBody: (type: String, syntax: AttributeSyntax)? {
        for attribute in self {
            if case .errorBody(let type, let syntax) = attribute {
                return (type, syntax)
            }
        }

        return nil
    }
}

extension API.Endpoint {
    func liveFunction(apiName: String, errorBodyType: String? = nil, builderThrows: Bool = false) -> Declaration {
        Declaration("func \(name)\(functionSignature)") {

            // 0. create a request builder

            "var req = \(builderThrows ? "try " : "")builder(method: \(method.inQuotes), path: \(path.inQuotes))"

            // 0b. static endpoint metadata (F-08) — Provider binds it to
            // PapyrusContext.endpoint around the interceptor chain.

            "req.endpoint = Papyrus.EndpointInfo(apiName: \(apiName.inQuotes), functionName: \(name.inQuotes), method: \(method.inQuotes), pathTemplate: \(path.inQuotes))"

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
            if let decodedType = tupleDecodedReturnType {
                // F-11 `(D, PapyrusResponse)`: validated like the Decodable
                // path (use a bare `PapyrusResponse` return for unvalidated
                // access), returning the decoded value and the raw response
                // together. Labeled tuple returns are satisfied by Swift's
                // tuple conversion.
                "let res = try await self.provider.request(&req)"
                if let errorBodyType {
                    "try res.validate(errorType: \(errorBodyType).self, using: req.responseBodyDecoder)"
                } else {
                    "try res.validate()"
                }
                "return (try res.decode(\(decodedType).self, using: req.responseBodyDecoder), res)"
            } else {
                switch responseType?.strippingPapyrusNamespace {
                case .none, "Void":
                    if let errorBodyType {
                        "try await self.provider.request(&req).validate(errorType: \(errorBodyType).self, using: req.responseBodyDecoder)"
                    } else {
                        "try await self.provider.request(&req).validate()"
                    }
                case "PapyrusResponse":
                    "return try await self.provider.request(&req)"
                case "StreamingResponse":
                    // F-03: the return type is the trigger (decision 4 — no
                    // separate @Streaming attribute). No validate, same raw
                    // convention as PapyrusResponse — the caller judges the
                    // head.
                    "return try await self.provider.stream(&req)"
                case .some:
                    "let res = try await self.provider.request(&req)"
                    if let errorBodyType {
                        "try res.validate(errorType: \(errorBodyType).self, using: req.responseBodyDecoder)"
                    } else {
                        "try res.validate()"
                    }
                    responseType.map { "return try res.decode(\($0).self, using: req.responseBodyDecoder)" }
                }
            }
        }
    }

    /// The decoded-value type of an F-11 tuple return: `"(User,
    /// PapyrusResponse)"` → `"User"`. Two elements, the second
    /// `PapyrusResponse` (`Papyrus.`-normalized); the reversed order was
    /// already rejected at parse time (`tupleResponseOrder`).
    private var tupleDecodedReturnType: String? {
        guard let responseType,
              let elements = responseType.tupleReturnElements, elements.count == 2,
              elements[1].type.strippingPapyrusNamespace == "PapyrusResponse" else {
            return nil
        }

        return elements[0].type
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
            "try req.addHeader(\(name.inQuotes), value: \(name), convertToHeaderCase: true)"
        case .path:
            "req.addParameter(\(name.inQuotes), value: \(name))"
        case .field:
            "try req.addField(\(name.inQuotes), value: \(name))"
        case .url:
            "req.setDynamicURL(\(name))"
        case .queryMap:
            """
            for (key, value) in \(name) {
                req.addQuery(key, value: value, mapKey: false)
            }
            """
        case .fieldMap:
            """
            for (key, value) in \(name) {
                try req.addField(key, value: value, mapKey: false)
            }
            """
        case .headerMap:
            "try req.addHeaders(\(name))"
        }
    }
}

extension EndpointAttribute {
    fileprivate func builderStatement() -> String? {
        switch self {
        case .errorBody:
            // Consumed by the response handling in liveFunction, not by the
            // request builder.
            nil
        case .timeout(let seconds, _):
            "req.timeout = \(seconds)"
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
            "try req.addHeaders(\(value))"
        case .keyMapping(let value):
            "req.keyMapping = \(value)"
        case .authorization(value: let value):
            "req.addAuthorization(\(value))"
        }
    }
}
