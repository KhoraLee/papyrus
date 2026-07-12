import SwiftSyntax

/// Parsed from function parameters; indicates parts of the request.
struct EndpointParameter {
    enum Kind {
        case body
        case field
        case query
        case header
        case path
        /// The request's dynamic URL (F-01) — `Url<String>`/`Url<URL>`.
        case url
        /// F-04 call-time-keyed maps — emitted as loops over the dictionary.
        case queryMap
        case fieldMap
        case headerMap
    }

    let label: String?
    let name: String
    let type: String
    let kind: Kind
    /// The parameter's syntax node, kept for anchoring diagnostics.
    let syntax: FunctionParameterSyntax

    init(_ parameter: FunctionParameterSyntax, httpMethod: String, pathParameters: [String]) {
        self.syntax = parameter
        self.label = parameter.label
        self.name = parameter.name
        self.type = parameter.typeName
        // Wrapper matching happens on the `Papyrus.`-normalized spelling so
        // `Papyrus.Query<Int>` classifies exactly like `Query<Int>` (instead
        // of silently falling through to `.field`). Only classification is
        // normalized — the generated signature keeps the user's original
        // spelling in `type`.
        let normalizedType = parameter.typeName.strippingPapyrusNamespace
        self.kind =
            if normalizedType.hasPrefix("Path<") {
                .path
            } else if normalizedType.hasPrefix("Body<") {
                .body
            } else if normalizedType.hasPrefix("Header<") {
                .header
            } else if normalizedType.hasPrefix("Field<") {
                .field
            } else if normalizedType.hasPrefix("Query<") {
                .query
            } else if normalizedType.hasPrefix("Url<") {
                .url
            } else if normalizedType.hasPrefix("QueryMap<") {
                .queryMap
            } else if normalizedType.hasPrefix("FieldMap<") {
                .fieldMap
            } else if normalizedType == "HeaderMap" {
                // No generic argument — an exact spelling. Other dictionary
                // types keep the method-based query/field fallback below.
                .headerMap
            } else if pathParameters.contains(name) {
                // if name matches a path param, infer this belongs in path
                .path
            } else if ["GET", "HEAD", "DELETE"].contains(httpMethod) {
                // if method is GET, HEAD, DELETE, infer query
                .query
            } else {
                // otherwise infer it's a body field
                .field
            }
    }
}
