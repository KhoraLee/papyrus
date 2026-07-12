import SwiftDiagnostics
import SwiftSyntax

struct API {
    struct Endpoint {
        /// Attributes to be applied to this endpoint. These take precedence
        /// over attributes at the API scope.
        let attributes: [EndpointAttribute]
        let method: String
        let path: String
        let pathParameters: [String]
        /// The name of the function defining this endpoint.
        let name: String
        /// The function's generic parameter clause (`<T: Decodable>`),
        /// carried through to the generated witness so generic endpoints
        /// keep their source spelling (MC-C4). `nil` for non-generic
        /// functions. The syntax node is kept (rather than its text) so
        /// diagnostics can anchor at the clause.
        let genericParameterClause: GenericParameterClauseSyntax?
        /// The function's trailing generic `where` clause, likewise carried
        /// verbatim onto the generated witness.
        let genericWhereClause: GenericWhereClauseSyntax?
        let parameters: [EndpointParameter]
        let responseType: String?
        /// The `@Default(["name": value])` marker, if present (F-09) —
        /// consumed by `DefaultsMacro`, inert elsewhere.
        let defaultsMarker: AttributeSyntax?
        /// Non-DSL Swift attributes on the endpoint's function
        /// (e.g. `@discardableResult`, `@available`, `@MainActor`),
        /// classified for the generation sites.
        let swiftAttributes: [SwiftAttribute]
    }

    static let httpMethods: Set<String> = [
        "GET", "DELETE", "PATCH", "POST", "PUT",
        "OPTIONS", "HEAD", "TRACE", "CONNECT", "HTTP"
    ]

    /// The name of the protocol defining the API.
    let name: String
    /// The access level of the API (public, internal, etc).
    let access: String?
    /// Attributes to be applied to every endpoint of this API.
    let attributes: [EndpointAttribute]
    /// Non-DSL Swift attributes on the protocol itself (e.g. `@available`,
    /// `@MainActor`), classified for propagation onto the generated types
    /// (MC-C9).
    let swiftAttributes: [SwiftAttribute]
    let endpoints: [Endpoint]
}

extension API {
    static func parse(_ decl: some DeclSyntaxProtocol) throws -> API {
        guard let proto = decl.as(ProtocolDeclSyntax.self) else {
            throw PapyrusDiagnostic.error(
                "APIs must be protocols for now",
                id: "protocolRequired",
                at: decl.declarationNameAnchor
            )
        }
        return try parse(proto)
    }

    static func parse(_ decl: some SwiftSyntax.DeclGroupSyntax) throws -> API {
        guard let proto = decl.as(ProtocolDeclSyntax.self) else {
            throw PapyrusDiagnostic.error(
                "APIs must be protocols for now",
                id: "protocolRequired",
                at: decl.declarationNameAnchor
            )
        }
        return try parse(proto)
    }

    private static func parse(_ proto: ProtocolDeclSyntax) throws -> API {
        try validateMembers(proto)

        return API(
            name: proto.protocolName,
            access: proto.access,
            attributes: proto.protocolAttributes.compactMap { EndpointAttribute($0) },
            swiftAttributes: proto.protocolAttributes.compactMap { SwiftAttribute($0) },
            endpoints: try proto.functions.map( { try parse($0) })
        )
    }

    /// Papyrus can only generate witnesses for instance function
    /// requirements (MC-C8). Every other requirement kind used to be
    /// silently ignored, leaving the generated type to fail conformance
    /// with no explanation; each one is now diagnosed explicitly — all in
    /// one pass, anchored at the offending member.
    ///
    /// Deliberately NOT diagnosed:
    /// - Protocol inheritance (`protocol Foo: Sendable`): a recommended
    ///   pattern. Inherited protocols whose requirements have
    ///   extension-provided defaults work fine with the generated types.
    /// - `typealias`es: not requirements; conformers inherit them.
    private static func validateMembers(_ proto: ProtocolDeclSyntax) throws {
        var diagnostics: [Diagnostic] = []

        func unsupported(_ kind: String, detail: String = "", at node: some SyntaxProtocol) {
            let message = PapyrusDiagnostic(
                "Papyrus protocols can only contain function requirements; \(kind) requirements are not supported\(detail).",
                id: "unsupportedProtocolMember",
                severity: .error
            )
            diagnostics.append(message.at(node))
        }

        for member in proto.memberBlock.members {
            let decl = member.decl
            if let function = decl.as(FunctionDeclSyntax.self) {
                // Static functions are `FunctionDeclSyntax` too, so they
                // used to slip through parsing and generate an
                // instance-method non-witness.
                let staticModifier = function.modifiers.first {
                    $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
                }
                if let staticModifier {
                    unsupported("static function", at: staticModifier)
                }
            } else if decl.is(VariableDeclSyntax.self) {
                unsupported("property", at: decl)
            } else if decl.is(InitializerDeclSyntax.self) {
                unsupported("initializer", at: decl)
            } else if decl.is(SubscriptDeclSyntax.self) {
                unsupported("subscript", at: decl)
            } else if decl.is(AssociatedTypeDeclSyntax.self) {
                unsupported(
                    "associatedtype",
                    detail: " (Papyrus protocols cannot be generic)",
                    at: decl
                )
            }
        }

        guard diagnostics.isEmpty else {
            throw DiagnosticsError(diagnostics: diagnostics)
        }
    }

    private static func parse(_ function: FunctionDeclSyntax) throws -> API.Endpoint {
        // Typed throws (MC-C7): `async throws(MyError)` parses with a plain
        // `throws` specifier, so it would pass the effects guard below and
        // silently generate an untyped-`throws` non-witness. Checked first —
        // and shared by @API, @Mock, and @Routes via this parse — so the
        // user gets the precise diagnostic instead of the generic shape
        // error. Guarded on swift-syntax 600+, where `throwsClause` exists;
        // earlier versions cannot parse typed throws at all, so the check is
        // unreachable there.
        #if canImport(SwiftSyntax600)
        if let throwsClause = function.signature.effectSpecifiers?.throwsClause,
           throwsClause.leftParen != nil {
            throw PapyrusDiagnostic.error(
                "Typed throws is not supported: generated endpoints also throw Papyrus errors (e.g. `PapyrusError`), so the function must use untyped `async throws`.",
                id: "typedThrowsUnsupported",
                at: throwsClause
            )
        }
        #endif

        guard function.effects == ["async", "throws"] else {
            let anchor = function.signature.effectSpecifiers.map { Syntax($0) }
                ?? Syntax(function.signature)
            throw PapyrusDiagnostic.error(
                "Function signature must have `async throws`.",
                id: "asyncThrowsRequired",
                at: anchor
            )
        }

        // F-11 tuple returns are `(D, PapyrusResponse)` — decoded value
        // first. The reversed spelling is a likely-enough mistake to name
        // explicitly instead of surfacing "tuple is not Decodable" later in
        // the client build.
        if let returnType = function.returnType,
           let elements = returnType.tupleReturnElements, elements.count == 2,
           elements[0].type.strippingPapyrusNamespace == "PapyrusResponse" {
            let anchor = function.signature.returnClause.map { Syntax($0) } ?? Syntax(function.signature)
            throw PapyrusDiagnostic.error(
                "Tuple returns put the decoded value first: use `(\(elements[1].type), PapyrusResponse)`.",
                id: "tupleResponseOrder",
                at: anchor
            )
        }

        let (method, path, pathParameters, pathArgument) = try parseMethodAndPath(function)
        let parameters = try function.parameters.compactMap {
            EndpointParameter($0, httpMethod: method, pathParameters: pathParameters)
        }.validated()
        try validateUrlParameters(parameters, path: path, pathArgument: pathArgument)

        return API.Endpoint(
            attributes: function.functionAttributes.compactMap { EndpointAttribute($0) },
            method: method,
            path: path,
            pathParameters: pathParameters,
            name: function.functionName,
            genericParameterClause: function.genericParameterClause,
            genericWhereClause: function.genericWhereClause,
            parameters: parameters,
            responseType: function.returnType,
            defaultsMarker: function.functionAttributes.first { $0.normalizedName == "Default" },
            swiftAttributes: function.functionAttributes.compactMap { SwiftAttribute($0) }
        )
    }

    /// F-01 dynamic URLs: a `Url<T>` parameter replaces the endpoint URL at
    /// call time, so it is mutually exclusive with a declared path and with
    /// `Path` parameters, unique per endpoint, non-optional, and limited to
    /// the types the runtime accepts (`String`, `Foundation.URL`).
    private static func validateUrlParameters(
        _ parameters: [EndpointParameter],
        path: String,
        pathArgument: ExprSyntax?
    ) throws {
        let urls = parameters.filter { $0.kind == .url }
        guard let url = urls.first else { return }

        if !path.isEmpty {
            let anchor: Syntax = pathArgument.map { Syntax($0) } ?? Syntax(url.syntax)
            throw PapyrusDiagnostic.error(
                "A Url parameter provides the request URL, so the method attribute must not also declare a path. Use the path-less form, e.g. `@GET`.",
                id: "urlWithPath",
                at: anchor
            )
        }

        guard urls.count <= 1 else {
            throw PapyrusDiagnostic.error(
                "Only one Url parameter is allowed per endpoint.",
                id: "multipleUrls",
                at: urls.dropFirst().map(\.syntax)
            )
        }

        let pathParameters = parameters.filter { $0.kind == .path }
        guard pathParameters.isEmpty else {
            throw PapyrusDiagnostic.error(
                "Path parameters can't be combined with a Url parameter — the dynamic URL replaces the endpoint path entirely.",
                id: "urlWithPathParameters",
                at: pathParameters.map(\.syntax)
            )
        }

        // `Url<String>` -> "String"; matching happens on the
        // `Papyrus.`-normalized spelling like the kind classification.
        let wrapped = String(url.type.strippingPapyrusNamespace.dropFirst("Url<".count).dropLast())

        guard !wrapped.hasSuffix("?"), !wrapped.hasPrefix("Optional<") else {
            throw PapyrusDiagnostic.error(
                "A Url parameter can't be optional — the URL is a precondition of building the request.",
                id: "urlOptional",
                at: url.syntax.type
            )
        }

        guard ["String", "Swift.String", "URL", "Foundation.URL"].contains(wrapped) else {
            throw PapyrusDiagnostic.error(
                "Url supports `String` and `Foundation.URL` values only; got `\(wrapped)`.",
                id: "urlUnsupportedType",
                at: url.syntax.type
            )
        }
    }

    private static func parseMethodAndPath(
        _ function: FunctionDeclSyntax
    ) throws -> (method: String, path: String, pathParameters: [String], pathArgument: ExprSyntax?) {
        var method, path: String?
        var pathArgument: ExprSyntax?
        for attribute in function.functionAttributes {
            // Normalized so `@Papyrus.GET(...)` matches like `@GET(...)`.
            let name = attribute.normalizedName
            guard name == "HTTP" || httpMethods.contains(name) else { continue }
            guard method == nil else {
                throw PapyrusDiagnostic.error(
                    "Multiple HTTP methods are not allowed",
                    id: "multipleHTTPMethods",
                    at: attribute
                )
            }

            // `@GET("/x")` carries an argument list; the path-less forms for
            // dynamic URLs (F-01) parse as nil arguments for bare `@GET` and
            // as an empty list for `@GET()` — both mean "no path".
            var list = [LabeledExprSyntax]()
            if case let .argumentList(arguments) = attribute.arguments {
                list = Array(arguments)
            }

            if name == "HTTP" {
                path = list.first?.expression.description.withoutQuotes
                method = list.dropFirst().first?.expression.description.withoutQuotes
            } else {
                method = name
                path = list.first?.expression.description.withoutQuotes ?? ""
            }
            pathArgument = list.first?.expression
        }

        guard let method, let path else {
            throw PapyrusDiagnostic.error(
                "No method or path!",
                id: "missingMethodOrPath",
                at: function.name
            )
        }

        return (method, path, path.papyrusPathParameters, pathArgument)
    }
}

extension API.Endpoint {
    /// Everything of the witness's signature after the bare function name:
    /// `<T: Decodable>(id: String) async throws -> T where T: Sendable`.
    /// Generic clauses are re-emitted as trimmed textual passthrough so the
    /// generated spelling stays faithful to the source (MC-C4).
    var functionSignature: String {
        let parameters = parameters.map {
            let name = [$0.label, $0.name]
                .compactMap { $0 }
                .joined(separator: " ")
            return "\(name): \($0.type)"
        }

        let genericParameters = genericParameterClause?.trimmedDescription ?? ""
        let whereClause = genericWhereClause.map { " \($0.trimmedDescription)" } ?? ""
        let returnType = responseType.map { " -> \($0)" } ?? ""
        return genericParameters
            + parameters.joined(separator: ", ").inParentheses
            + " async throws"
            + returnType
            + whereClause
    }
}

extension [EndpointParameter] {
    fileprivate func validated() throws -> [EndpointParameter] {
        let bodies = filter { $0.kind == .body }
        // FieldMap (F-04) shares Field's exclusivity with Body.
        let fields = filter { $0.kind == .field || $0.kind == .fieldMap }

        if let body = bodies.first, let field = fields.first {
            // Anchor at whichever of the two conflicting parameters appears
            // later in the parameter list — it introduced the conflict.
            let offending = body.syntax.position > field.syntax.position ? body : field
            throw PapyrusDiagnostic.error(
                "Can't have Body and Field!",
                id: "bodyAndFieldExclusive",
                at: offending.syntax
            )
        }

        guard bodies.count <= 1 else {
            // Anchor at every duplicate body beyond the first.
            throw PapyrusDiagnostic.error(
                "Can only have one Body!",
                id: "multipleBodies",
                at: bodies.dropFirst().map(\.syntax)
            )
        }

        return self
    }
}
