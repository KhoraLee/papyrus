import SwiftSyntax
import SwiftSyntaxMacros

public struct RoutesMacro: PeerMacro, ExtensionMacro {

    // MARK: PeerMacro

    public static func expansion(
        of attribute: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try [
            API.parse(declaration)
                .registry()
                .declSyntax(),
        ]
    }

    // MARK: ExensionMacro

    public static func expansion(
        of node: SwiftSyntax.AttributeSyntax,
        attachedTo declaration: some SwiftSyntax.DeclGroupSyntax,
        providingExtensionsOf type: some SwiftSyntax.TypeSyntaxProtocol,
        conformingTo protocols: [SwiftSyntax.TypeSyntax],
        in context: some SwiftSyntaxMacros.MacroExpansionContext
    ) throws -> [SwiftSyntax.ExtensionDeclSyntax] {
        try [
            API.parse(declaration)
                .routesExtension()
                .extensionDeclSyntax()
        ]
    }
}

extension API {
    func registry() -> Declaration {
        Declaration("enum \(name)Routes", isType: true) {
            Declaration("static func register(api: \(name), router: PapyrusRouter)") {
                for endpoint in endpoints {
                    endpoint.registerStatement()
                }
            }

            Declaration("static func parser(req: RouterRequest) -> RequestParser") {
                if attributes.isEmpty {
                    "RequestParser(req: req)"
                } else {
                    "var req = RequestParser(req: req)"

                    for modifier in attributes {
                        modifier.parserStatement()
                    }

                    "return req"
                }
            }
            .private()
        }
        .private()
    }

    func routesExtension() -> Declaration {
        // Not matched by the old substring inference ("extension" contains no
        // type keyword), but an extension body is a member container: flagged
        // explicitly. Currently a single member, so `organized()` is a no-op.
        Declaration("extension \(name)", isType: true) {
            Declaration("func registerHandlers(_ of: (any \(name)).Type = \(name).self, on router: PapyrusRouter)") {
                "\(name)Routes.register(api: self, router: router)"
            }
        }
        .access(access)
    }
}

extension API.Endpoint {
    func registerStatement() -> Declaration {
        Declaration("router.register(method: \(method.inQuotes), path: \(path.inQuotes))", "req") {
            if !parameters.isEmpty {
                "let req = parser(req: req)"
            }

            let fields = parameters.filter { $0.kind == .field }
            if !fields.isEmpty {
                Declaration("struct Body: Decodable", isType: true) {
                    for field in fields {
                        "let \(field.name): \(field.type)"
                    }
                }

                "let body = try req.getBody(Body.self)"
            }

            let queries = parameters.filter { $0.kind == .query }
            if !queries.isEmpty {
                Declaration("struct Query: Decodable", isType: true) {
                    for query in queries {
                        "let \(query.name): \(query.type)"
                    }
                }

                "let query = try req.getQuery(Query.self)"
            }

            for parameter in parameters {
                parameter.parserStatement(path: path)
            }

            let arguments = parameters.map(\.argumentString).joined(separator: ", ").inParentheses
            let status = method == "POST" ? 201 : 200
            if responseType == "Void" || responseType == nil {
                "try await api.\(name)\(arguments)"
                "return RouterResponse(\(status))"
            } else {
                "let value = try await api.\(name)\(arguments)"
                "let data = try JSONEncoder().encode(value)"
                "return RouterResponse(\(status), body: data)"
            }
        }
    }
}

extension EndpointParameter {
    fileprivate var argumentString: String {
        let argumentLabel = label == "_" ? nil : label ?? name
        let label = argumentLabel.map { "\($0): " } ?? ""
        let prefix = switch kind {
        case .field: "body."
        case .query: "query."
        default:     ""
        }
        return label + prefix + name
    }
}

extension EndpointAttribute {
    fileprivate func parserStatement() -> String? {
        switch self {
        case .keyMapping(let value):
            "req.keyMapping = \(value)"
        case .json:
            "req.requestBodyDecoder = JSONDecoder()"
        case .urlForm:
            "req.requestBodyDecoder = URLEncodedFormDecoder()"
        case .multipart:
            "req.requestBodyDecoder = MultipartDecoder()"
        case .converter: // custom decoding will need to be at the Router level
            nil
        case .authorization, .headers: // nothing to parse here
            nil
        case .errorBody: // client-side response typing (F-02); B1 deferred
            nil
        case .timeout: // client-side transport setting (F-07)
            nil
        }
    }
}

extension EndpointParameter {
    fileprivate func parserStatement(path: String) -> String? {
        switch kind {
        case .body:
            "let \(name): \(type) = try req.getBody(\(type).self)"
        case .header:
            "let \(name): \(type) = try req.getHeader(\(name.inQuotes))"
        case .path:
            "let \(name): \(type) = try req.getParameter(\(name.inQuotes), path: \(path.inQuotes))"
        case .field, .query:
            nil
        case .url:
            // Client-side only (F-01 dynamic URLs) — a server route has no
            // dynamic URL to parse. @Routes is deferred (B1); revisit there.
            nil
        case .queryMap, .fieldMap, .headerMap:
            // F-04 call-time maps; @Routes is deferred (B1).
            nil
        }
    }
}
