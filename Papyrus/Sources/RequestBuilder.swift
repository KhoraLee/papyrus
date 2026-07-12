import Foundation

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
    public var parameters: [String: String]
    public var headers: [String: String]
    public var queries: [ContentKey: ContentValue]
    public var body: Content?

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

    public mutating func addQuery<E: Encodable>(_ key: String, value: E?, mapKey: Bool = true) {
        guard let value else { return }
        let key: ContentKey = mapKey ? .implicit(key) : .explicit(key)
        queries[key] = ContentValue(value)
    }

    public mutating func addHeaders(_ headerDict: [String: String]) {
        for (key, value) in headerDict {
            addHeader(key, value: value, convertToHeaderCase: false)
        }
    }

    public mutating func addHeader<L: LosslessStringConvertible>(_ key: String, value: L?, convertToHeaderCase: Bool = true) {
        guard let value else { return }
        let key = convertToHeaderCase ? key.httpHeaderCase() : key
        headers[key] = value.description
    }

    public mutating func addAuthorization(_ header: AuthorizationHeader) {
        headers["Authorization"] = header.value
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
        let trailingSlash = baseURL.last == "/" ? "" : "/"
        let urlString = try baseURL + trailingSlash + parameterizedPath() + queryString()
        guard let url = URL(string: urlString) else {
            throw PapyrusError("Invalid URL: \(urlString)")
        }

        return url
    }

    public func bodyAndHeaders() throws -> (Data?, [String: String]) {
        let body = try bodyData()
        var headers = headers
        if let body {
            // A user-set `Content-Type` (via addHeader / @Headers) wins over
            // the encoder's. Note that for multipart requests the encoder's
            // contentType carries the boundary, so overriding it is almost
            // certainly a mistake — but the user's explicit header is
            // respected uniformly.
            let hasUserContentType = headers.keys.contains {
                $0.caseInsensitiveCompare("Content-Type") == .orderedSame
            }
            if !hasUserContentType {
                headers["Content-Type"] = requestBodyEncoder.contentType
            }

            // Same case-insensitive gate for `Content-Length`: if the user
            // set it under any casing, don't emit a second, differently-cased
            // key (URLRequest would pick one nondeterministically).
            let hasUserContentLength = headers.keys.contains {
                $0.caseInsensitiveCompare("Content-Length") == .orderedSame
            }
            if !hasUserContentLength {
                headers["Content-Length"] = "\(body.count)"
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

        let missingParameters = pathComponents.compactMap { component -> String? in
            guard let name = component.papyrusPathParameterName else { return nil }
            return parameters[name] == nil ? name : nil
        }

        guard missingParameters.isEmpty else {
            let list = missingParameters.map { "`\($0)`" }.joined(separator: ", ")
            throw PapyrusError("Missing values for path parameters \(list) in path `\(path)`. Provide each with addParameter(_:value:).")
        }

        return try parameters.reduce(into: pathComponents) { newPath, component in
            let colonToken = ":\(component.key)"[...]
            let curlyToken = "{\(component.key)}"[...]
            let indices = newPath.indices.filter { newPath[$0] == colonToken || newPath[$0] == curlyToken }
            guard !indices.isEmpty else {
                throw PapyrusError("Tried to set path parameter `\(component.key)` but did not find `:\(component.key)` or `{\(component.key)}` in path `\(path)`.")
            }

            let encodedValue = component.value.addingPercentEncoding(withAllowedCharacters: .urlPathSegmentAllowed) ?? component.value
            for index in indices {
                newPath[index] = encodedValue[...]
            }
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
    
    private func queryString() throws -> String {
        guard !queries.isEmpty else {
            return ""
        }

        var prefix = path.contains("?") ? "&" : "?"
        if path.last == "?" {
            prefix = ""
        }

        let dict = try mappedDictionary(of: queries)
        return try prefix + queryEncoder.encode(dict)
    }
}

extension Substring {
    /// The name of the path parameter this whole path segment represents
    /// (":id" or "{id}"), or nil if the segment is static content. Mirrors
    /// `papyrusPathParameters` in the macro plugin: a colon or brace
    /// elsewhere in a segment does not make it a parameter.
    fileprivate var papyrusPathParameterName: String? {
        if hasPrefix(":") {
            return String(dropFirst())
        } else if hasPrefix("{") && hasSuffix("}") {
            return String(dropFirst().dropLast())
        } else {
            return nil
        }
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
