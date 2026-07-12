import Foundation
import HTTPTypes

public struct RequestBuilder {
    public struct AuthorizationHeader {
        public let value: String

        public init(value: String) {
            self.value = value
        }

        public static func bearer(_ token: String) -> AuthorizationHeader {
            AuthorizationHeader(value: "Bearer \(token)")
        }

        public static func basic(username: String, password: String) -> AuthorizationHeader {
            let unencoded = username + ":" + password
            let base64Encoded = Data(unencoded.utf8).base64EncodedString()
            return AuthorizationHeader(value: "Basic \(base64Encoded)")
        }
    }

    public enum ContentKey: Hashable, ExpressibleByStringLiteral {
        /// The key was explicitly defined by the user, i.e.
        /// `@Path("explicit-key") key: String`. It won't
        /// be affected by custom KeyMapping.
        case explicit(String)
        /// The key was implied defined by the parameter label, i.e.
        /// `@Path implicitKey: String`. It will be affected by
        /// custom `KeyMapping`.
        case implicit(String)

        public init(stringLiteral value: String) {
            self = .explicit(value)
        }

        public func hash(into hasher: inout Hasher) {
            switch self {
            case .explicit(let value):
                hasher.combine(value)
            case .implicit(let value):
                hasher.combine(value)
            }
        }

        fileprivate func mapped(_ keyMapping: KeyMapping?) -> String {
            switch self {
            case .explicit(let value):
                return value
            case .implicit(let value):
                guard let keyMapping else { return value }
                return keyMapping.encode(value)
            }
        }
    }

    public struct ContentValue: Encodable {
        private let _encode: (inout any SingleValueEncodingContainer) throws -> Void

        public init<T: Encodable>(_ wrapped: T) {
            _encode = { container in
                try container.encode(wrapped)
            }
        }

        // MARK: Encodable

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try _encode(&container)
        }
    }

    public enum Content {
        case value(ContentValue)
        case fields([ContentKey: ContentValue])
        case multipart([ContentKey: Part])
    }

    // MARK: Data
    public var baseURL: String
    public var method: String
    public var path: String
    /// A call-time replacement for the endpoint's URL (F-01, Retrofit
    /// `@Url`). When set, `fullURL()` ignores `path` and resolves this
    /// string against `baseURL` with `URL(string:relativeTo:)` — RFC 3986
    /// browser-link semantics: absolute URLs replace the base entirely,
    /// `/rooted` paths keep the authority, and relative paths replace the
    /// base's last segment. Unlike Retrofit, `baseURL` is free-form, so a
    /// missing trailing slash changes relative resolution
    /// (`…/api` + `"foo"` → `…/foo`, `…/api/` + `"foo"` → `…/api/foo`).
    /// The value is sent as given — it is never percent-(re)encoded —
    /// while added queries are encoded as usual and appended. Mutually
    /// exclusive with path parameters.
    public var dynamicURL: String?
    public var parameters: [String: String]
    /// The request's header fields. Duplicate names are preserved in
    /// insertion order (`HTTPFields`); lookups via `HTTPField.Name` are
    /// case-insensitive.
    public var headers: HTTPFields
    public var queries: [ContentKey: ContentValue]
    public var body: Content?
    /// The originating endpoint's static metadata (F-08). Filled by the
    /// generated code; `Provider` binds it to `PapyrusContext.endpoint`
    /// around the interceptor chain. `RequestModifier`s read it here
    /// directly. Nil for manually built requests.
    public var endpoint: EndpointInfo?
    /// Per-request timeout in seconds (F-07 `@Timeout`); nil keeps the
    /// transport's default. Applied by `Provider` after the service builds
    /// the request — request types that don't implement
    /// `PapyrusRequest.timeout` silently ignore it. For `URLRequest` this
    /// is URLSession's *idle* timeout (`timeoutInterval`), not a
    /// whole-request limit.
    public var timeout: TimeInterval?

    // MARK: Configuration

    private let provider: any CoderProvider
    public var keyMapping: KeyMapping? {
        didSet { remapCoders() }
    }

    public var queryEncoder: URLEncodedFormEncoder {
        get { return _mappedQueryEncoder }
        set {
            _queryEncoder = newValue
            _mappedQueryEncoder = newValue.with(keyMapping: keyMapping)
        }
    }

    public var requestBodyEncoder: any HTTPBodyEncoder {
        get { return _mappedRequestBodyEncoder }
        set {
            _requestBodyEncoder = newValue
            _mappedRequestBodyEncoder = newValue.with(keyMapping: keyMapping)
        }
    }

    public var responseBodyDecoder: any HTTPBodyDecoder {
        get { return _mappedResponseBodyDecoder }
        set {
            _responseBodyDecoder = newValue
            _mappedResponseBodyDecoder = newValue.with(keyMapping: keyMapping)
        }
    }

    // The coders as configured by the provider or the user, plus their
    // key-mapped counterparts. Mapping is applied once when the coder or the
    // KeyMapping changes rather than on every access (audit m6); the mapped
    // value equals the raw one while `keyMapping` is nil.
    private var _queryEncoder: URLEncodedFormEncoder
    private var _requestBodyEncoder: any HTTPBodyEncoder
    private var _responseBodyDecoder: any HTTPBodyDecoder
    private var _mappedQueryEncoder: URLEncodedFormEncoder
    private var _mappedRequestBodyEncoder: any HTTPBodyEncoder
    private var _mappedResponseBodyDecoder: any HTTPBodyDecoder

    private mutating func remapCoders() {
        _mappedQueryEncoder = _queryEncoder.with(keyMapping: keyMapping)
        _mappedRequestBodyEncoder = _requestBodyEncoder.with(keyMapping: keyMapping)
        _mappedResponseBodyDecoder = _responseBodyDecoder.with(keyMapping: keyMapping)
    }

    public init(baseURL: String, method: String, path: String, provider: any CoderProvider = DefaultProvider()) {
        self.baseURL = baseURL
        self.method = method
        self.path = path
        self.parameters = [:]
        self.headers = [:]
        self.queries = [:]
        self.provider = provider
        let queryEncoder = provider.provideQueryEncoder()
        let bodyEncoder = provider.provideHttpBodyEncoder()
        let bodyDecoder = provider.provideHttpBodyDecoder()
        self._queryEncoder = queryEncoder
        self._requestBodyEncoder = bodyEncoder
        self._responseBodyDecoder = bodyDecoder
        self._mappedQueryEncoder = queryEncoder
        self._mappedRequestBodyEncoder = bodyEncoder
        self._mappedResponseBodyDecoder = bodyDecoder
        self.body = nil
    }

    // MARK: Building

    public mutating func addParameter<L: LosslessStringConvertible>(_ key: String, value: L) {
        parameters[key] = value.description
    }

    /// Sets the request's dynamic URL — see ``dynamicURL`` for the
    /// resolution semantics.
    public mutating func setDynamicURL(_ url: String) {
        dynamicURL = url
    }

    /// Sets the request's dynamic URL from a `URL` — see ``dynamicURL``
    /// for the resolution semantics.
    public mutating func setDynamicURL(_ url: URL) {
        dynamicURL = url.absoluteString
    }

    public mutating func addQuery<E: Encodable>(_ key: String, value: E?, mapKey: Bool = true) {
        guard let value else { return }
        let key: ContentKey = mapKey ? .implicit(key) : .explicit(key)
        queries[key] = ContentValue(value)
    }

    public mutating func addHeaders(_ headerDict: [String: String]) throws {
        // Sorted so that an invalid name in the dictionary throws
        // deterministically, not based on dictionary iteration order.
        for (key, value) in headerDict.sorted(by: { $0.key < $1.key }) {
            try addHeader(key, value: value, convertToHeaderCase: false)
        }
    }

    /// Adds a header field. Throws `PapyrusError` if `key` is not a valid
    /// HTTP field name (RFC 9110 token); values are legalized by
    /// `HTTPFields` (invalid bytes become spaces), never trapped on.
    /// Setting an existing name replaces its value.
    public mutating func addHeader<L: LosslessStringConvertible>(_ key: String, value: L?, convertToHeaderCase: Bool = true) throws {
        guard let value else { return }
        let key = convertToHeaderCase ? key.httpHeaderCase() : key
        guard let name = HTTPField.Name(key) else {
            throw PapyrusError("Invalid HTTP header name: `\(key)`.")
        }

        headers[name] = value.description
    }

    public mutating func addAuthorization(_ header: AuthorizationHeader) {
        headers[.authorization] = header.value
    }

    public mutating func setBody<E: Encodable>(_ value: E) throws {
        if let body = body {
            throw PapyrusError("Tried to set a request @Body to type \(E.self), but it already had one: \(body).")
        }

        body = .value(ContentValue(value))
    }

    public mutating func addField(_ key: String, value: Part, mapKey: Bool = true) throws {
        var parts: [ContentKey: Part] = [:]
        if let body = body {
            guard case .multipart(let existingParts) = body else {
                throw PapyrusError("Tried to add a multipart Part, \(key), to a request but it already had non multipart fields added to it. If you use @Multipart, all fields on the request must be of type Part.")
            }

            parts = existingParts
        }

        let key: ContentKey = mapKey ? .implicit(key) : .explicit(key)
        parts[key] = value
        body = .multipart(parts)
    }

    public mutating func addField<E: Encodable>(_ key: String, value: E?, mapKey: Bool = true) throws {
        guard let value else { return }

        // Multipart context (upstream #62): non-Part fields are converted
        // to Parts at add time, so Part and non-Part fields can mix in any
        // order. The context is judged by the CONFIGURED encoder — the
        // generated code emits @Multipart's encoder assignment before any
        // field statements; manual builder users must likewise set
        // `requestBodyEncoder` before adding fields, or the historic
        // mutual-exclusion errors below apply.
        if requestBodyEncoder is MultipartEncoder {
            try addField(key, value: Part.converting(value), mapKey: mapKey)
            return
        }

        var fields: [ContentKey: ContentValue] = [:]
        if let body = body {
            guard case .fields(let existingFields) = body else {
                throw PapyrusError("Tried to add a Field, \(key): \(E.self), to a request, but it already had Body or Multipart parameters, \(body). Body, Field, and Multipart are mutually exclusive.")
            }

            fields = existingFields
        }

        let key: ContentKey = mapKey ? .implicit(key) : .explicit(key)
        fields[key] = ContentValue(value)
        body = .fields(fields)
    }
    
    // MARK: Creating Request Parts

    public func fullURL() throws -> URL {
        if let dynamicURL {
            return try resolvedDynamicURL(dynamicURL)
        }

        let trailingSlash = baseURL.last == "/" ? "" : "/"
        let urlString = try baseURL + trailingSlash + parameterizedPath() + queryString(appendingTo: path)
        guard let url = URL(string: urlString) else {
            throw PapyrusError("Invalid URL: \(urlString)")
        }

        return url
    }

    private func resolvedDynamicURL(_ dynamicURL: String) throws -> URL {
        // The macro rejects `Url` + `Path` at compile time; this guards
        // manual builder use.
        guard parameters.isEmpty else {
            let list = parameters.keys.sorted().map { "`\($0)`" }.joined(separator: ", ")
            throw PapyrusError("Tried to set path parameters \(list) on a request with a dynamic URL. A dynamic URL replaces the endpoint path entirely, so path parameters cannot be combined with it.")
        }

        guard let resolved = URL(string: dynamicURL, relativeTo: URL(string: baseURL))?.absoluteURL else {
            throw PapyrusError("Malformed dynamic URL '\(dynamicURL)' against base '\(baseURL)'.")
        }

        // The "?" vs "&" decision must look at the dynamic URL itself —
        // the endpoint `path` is empty here (m2 rule, new input).
        let urlString = try resolved.absoluteString + queryString(appendingTo: resolved.absoluteString)
        guard let url = URL(string: urlString) else {
            throw PapyrusError("Invalid URL: \(urlString)")
        }

        return url
    }

    public func bodyAndHeaders() throws -> (Data?, HTTPFields) {
        let body = try bodyData()
        var headers = headers
        if let body {
            // A user-set `Content-Type` (via addHeader / @Headers) wins over
            // the encoder's. Note that for multipart requests the encoder's
            // contentType carries the boundary, so overriding it is almost
            // certainly a mistake — but the user's explicit header is
            // respected uniformly. (`HTTPFields` lookups are
            // case-insensitive, so any user casing is honored.)
            if !headers.contains(.contentType) {
                headers[.contentType] = requestBodyEncoder.contentType
            }

            if !headers.contains(.contentLength) {
                headers[.contentLength] = "\(body.count)"
            }
        }

        return (body, headers)
    }

    private func parameterizedPath() throws -> String {
        // The joining slash between baseURL and path is supplied by
        // fullURL(), so exactly one leading slash is consumed here; every
        // other slash the user wrote — internal empty segments and the
        // trailing slash — is preserved (audit m1 / upstream #67: servers
        // may distinguish `/x` from `/x/`).
        let normalizedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var pathComponents = normalizedPath.split(separator: "/", omittingEmptySubsequences: false)
        var staticQuery: Substring? = nil

        if let lastComponent = pathComponents.last, let startOfQuery = lastComponent.firstIndex(of: "?") {
            pathComponents.removeLast()
            staticQuery = lastComponent.suffix(from: startOfQuery)
            pathComponents.append(lastComponent.prefix(upTo: startOfQuery))
        }

        let tokenizedComponents = pathComponents.map(\.papyrusPathTokens)
        let templateNames = tokenizedComponents.flatMap { $0.compactMap(\.parameterName) }

        var missingParameters: [String] = []
        for name in templateNames where parameters[name] == nil && !missingParameters.contains(name) {
            missingParameters.append(name)
        }

        guard missingParameters.isEmpty else {
            let list = missingParameters.map { "`\($0)`" }.joined(separator: ", ")
            throw PapyrusError("Missing values for path parameters \(list) in path `\(path)`. Provide each with addParameter(_:value:).")
        }

        for key in parameters.keys where !templateNames.contains(key) {
            throw PapyrusError("Tried to set path parameter `\(key)` but did not find `:\(key)` or `{\(key)}` in path `\(path)`.")
        }

        return try tokenizedComponents.map { tokens in
            try tokens.map { token -> String in
                switch token {
                case .literal(let literal):
                    return String(literal)
                case .parameter(let name):
                    // Guaranteed by the missing-parameters check above.
                    guard let value = parameters[name] else {
                        throw PapyrusError("Missing value for path parameter `\(name)` in path `\(path)`.")
                    }

                    // Only the parameter value is percent-encoded — literal
                    // parts of the segment are sent as written.
                    return value.addingPercentEncoding(withAllowedCharacters: .urlPathSegmentAllowed) ?? value
                }
            }.joined()
        }.joined(separator: "/") + (staticQuery ?? "")
    }

    private func bodyData() throws -> Data? {
        switch body {
        case .none:
            return nil
        case .value(let value):
            return try requestBodyEncoder.encode(value)
        case .multipart(let fields):
            let dict = try mappedDictionary(of: fields)
            return try requestBodyEncoder.encode(dict)
        case .fields(let fields):
            let dict = try mappedDictionary(of: fields)
            return try requestBodyEncoder.encode(dict)
        }
    }

    /// Maps the given content keys with `keyMapping`, throwing a
    /// `PapyrusError` if two keys map to the same string instead
    /// of crashing on a duplicate key.
    private func mappedDictionary<Value>(of content: [ContentKey: Value]) throws -> [String: Value] {
        var dict: [String: Value] = [:]
        dict.reserveCapacity(content.count)
        for (key, value) in content {
            let mappedKey = key.mapped(keyMapping)
            guard dict.updateValue(value, forKey: mappedKey) == nil else {
                throw PapyrusError("Multiple keys map to the same value, '\(mappedKey)'. Ensure that no keys collide after applying the endpoint's KeyMapping.")
            }
        }

        return dict
    }
    
    /// Serializes `queries`, prefixed for appending to `target` (the
    /// endpoint path, or the resolved dynamic URL): "&" if `target`
    /// already has a query, "" if it ends in a bare "?".
    private func queryString(appendingTo target: String) throws -> String {
        guard !queries.isEmpty else {
            return ""
        }

        var prefix = target.contains("?") ? "&" : "?"
        if target.last == "?" {
            prefix = ""
        }

        let dict = try mappedDictionary(of: queries)
        return try prefix + queryEncoder.encode(dict)
    }
}

/// One piece of a path segment: static text or a `:name`/`{name}`
/// parameter to substitute.
enum PapyrusPathToken {
    case literal(Substring)
    case parameter(String)

    var parameterName: String? {
        if case .parameter(let name) = self { name } else { nil }
    }
}

extension Substring {
    /// Tokenizes this path segment into literal runs and path parameters
    /// (upstream #60: `/cask/:name.json` is the parameter `name` plus the
    /// literal suffix `.json`).
    ///
    /// Rules — this MUST stay character-for-character equivalent to
    /// `papyrusPathParameters` in the macro plugin
    /// (`PapyrusPlugin/Sources/Extensions/String+Utilities.swift`); change
    /// the two together:
    /// - A parameter starts at a `:` that sits at a boundary (segment start,
    ///   or right after a character that is not `[A-Za-z0-9_]`, or right
    ///   after another parameter) and is followed by at least one identifier
    ///   character. Its name is the maximal `[A-Za-z0-9_]+` run; whatever
    ///   follows is literal. A `:` inside an identifier run (`10:30`) is
    ///   static content.
    /// - A `{name}` parameter can sit anywhere; the closing brace is its
    ///   boundary. An unclosed or empty brace is static content.
    var papyrusPathTokens: [PapyrusPathToken] {
        var tokens: [PapyrusPathToken] = []
        var literalStart = startIndex
        var cursor = startIndex
        var previousIsIdentifier = false

        func flushLiteral(upTo end: Index) {
            if literalStart < end {
                tokens.append(.literal(self[literalStart..<end]))
            }
        }

        while cursor < endIndex {
            let character = self[cursor]
            if character == ":", !previousIsIdentifier {
                let nameStart = index(after: cursor)
                var nameEnd = nameStart
                while nameEnd < endIndex, self[nameEnd].isPathParameterIdentifier {
                    nameEnd = index(after: nameEnd)
                }

                if nameEnd > nameStart {
                    flushLiteral(upTo: cursor)
                    tokens.append(.parameter(String(self[nameStart..<nameEnd])))
                    literalStart = nameEnd
                    cursor = nameEnd
                    previousIsIdentifier = false
                    continue
                }
            } else if character == "{" {
                let nameStart = index(after: cursor)
                if nameStart < endIndex, let close = self[nameStart...].firstIndex(of: "}"), close > nameStart {
                    flushLiteral(upTo: cursor)
                    tokens.append(.parameter(String(self[nameStart..<close])))
                    literalStart = index(after: close)
                    cursor = literalStart
                    previousIsIdentifier = false
                    continue
                }
            }

            previousIsIdentifier = character.isPathParameterIdentifier
            cursor = index(after: cursor)
        }

        flushLiteral(upTo: endIndex)
        return tokens
    }
}

extension Character {
    /// `[A-Za-z0-9_]` — the characters that may make up a `:name` path
    /// parameter name.
    fileprivate var isPathParameterIdentifier: Bool {
        isASCII && (isLetter || isNumber || self == "_")
    }
}

extension CharacterSet {
    /// Characters allowed in a single URL path segment: `.urlPathAllowed`
    /// without `/`, so that path parameter values cannot inject extra
    /// path components.
    fileprivate static let urlPathSegmentAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
}

extension String {
    /// Converts a `camelCase` String to `Http-Header-Case`. Strings already
    /// containing a `-` are assumed to be header case and returned unchanged.
    fileprivate func httpHeaderCase() -> String {
        guard !contains("-") else { return self }
        let snakeCase = KeyMapping.snakeCase.encode(self)
        let kebabCase = snakeCase
            .components(separatedBy: "_")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: "-")
        return kebabCase
    }
}
