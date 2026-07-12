import SwiftSyntax

/// To be parsed from protocol and function attributes. Modifies requests /
/// responses in some way.
enum EndpointAttribute {
    case json(encoder: String, decoder: String)
    case urlForm(encoder: String)
    case multipart(encoder: String)
    case converter(encoder: String, decoder: String)
    case keyMapping(value: String)
    case headers(value: String)
    case authorization(value: String)
    /// F-02 `@ErrorBody(SomeType.self)`. Unlike every other case this does
    /// not emit a builder statement — it changes the generated response
    /// handling (`validate(errorType:using:)`). The syntax node is carried
    /// for anchoring the `errorBodyIgnored` warning.
    case errorBody(type: String, syntax: AttributeSyntax)
    /// F-07 `@Timeout(30)`. The argument expression text is preserved
    /// (non-literals like `Config.slow` pass through); the syntax node
    /// anchors the negative-literal warning.
    case timeout(seconds: String, syntax: AttributeSyntax)

    /// Every attribute name this type parses; used by
    /// `AttributeClassification` to recognize the Papyrus DSL by name, even
    /// for malformed uses that fail to parse below.
    static let names: Set<String> = [
        "Headers", "JSON", "URLForm", "Multipart", "Coder", "KeyMapping", "Authorization", "ErrorBody", "Timeout"
    ]

    init?(_ attribute: AttributeSyntax) {
        let arguments = attribute.labeledArguments
        let firstArgument = arguments.first?.value
        let secondArgument = arguments.count > 1 ? arguments[1].value : nil
        // Normalized so `@Papyrus.Headers(...)` parses like `@Headers(...)`.
        switch attribute.normalizedName {
        case "Headers":
            guard let firstArgument else { return nil }
            self = .headers(value: firstArgument)
        case "JSON":
            let encoder = arguments.first(where: { $0.label == "encoder" })?.value ?? "JSONEncoder()"
            let decoder = arguments.first(where: { $0.label == "decoder" })?.value ?? "JSONDecoder()"
            self = .json(encoder: encoder, decoder: decoder)
        case "URLForm":
            self = .urlForm(encoder: firstArgument ?? "URLEncodedFormEncoder()")
        case "Multipart":
            self = .multipart(encoder: firstArgument ?? "MultipartEncoder()")
        case "Coder":
            guard let firstArgument, let secondArgument else { return nil }
            self = .converter(encoder: firstArgument, decoder: secondArgument)
        case "KeyMapping":
            guard let firstArgument else { return nil }
            self = .keyMapping(value: firstArgument)
        case "Authorization":
            guard let firstArgument else { return nil }
            self = .authorization(value: firstArgument)
        case "Timeout":
            guard let firstArgument else { return nil }
            self = .timeout(seconds: firstArgument, syntax: attribute)
        case "ErrorBody":
            guard let firstArgument else { return nil }
            // `"APIErrorPayload.self"` -> `"APIErrorPayload"`; the generated
            // code re-appends `.self` where a metatype is needed.
            let type = firstArgument.hasSuffix(".self")
                ? String(firstArgument.dropLast(".self".count))
                : firstArgument
            self = .errorBody(type: type, syntax: attribute)
        default:
            return nil
        }
    }
}
