/// Internal representation of URL encoded form data used by both encode and decode
enum URLEncodedFormNode: CustomStringConvertible, Equatable {
    /// holds a value
    case leaf(NodeValue?)
    /// holds a map of strings to nodes
    case map(Map)
    /// holds an array of nodes
    case array(Array)

    enum Error: Swift.Error {
        case failedToDecode(String? = nil)
        case notSupported
    }

    /// Initialize node from URL encoded form data
    /// - Parameter string: URL encoded form data
    init(from string: String, keyMapping: KeyMapping) throws {
        self = try Self.decode(string, keyMapping: keyMapping)
    }

    var description: String {
        self.encode("")
    }

    /// Create `URLEncodedFormNode` from URL encoded form data
    /// - Parameter string: URL encoded form data
    private static func decode(_ string: String, keyMapping: KeyMapping) throws -> URLEncodedFormNode {
        let split = string.split(separator: "&")
        let node = Self.map(.init(keyMapping: keyMapping))
        try split.forEach {
            if let equals = $0.firstIndex(of: "=") {
                // "+" means space in both keys and values; convert before
                // percent-decoding so an encoded "%2B" stays a literal "+".
                let before = $0[..<equals].replacingOccurrences(of: "+", with: " ").removingPercentEncoding
                let afterEquals = $0.index(after: equals)
                let after = $0[afterEquals...].replacingOccurrences(of: "+", with: " ")
                guard let key = before else { throw Error.failedToDecode("Failed to percent decode \($0)") }

                guard let keys = KeyParser.parse(key) else { throw Error.failedToDecode("Unexpected key value") }
                guard let value = NodeValue(percentEncoded: after) else { throw Error.failedToDecode("Failed to percent decode \(after)") }

                try node.addValue(keys: keys[...], value: value, keyMapping: keyMapping)
            }
        }
        return node
    }

    /// Add URL encoded string to node
    /// - Parameters:
    ///   - keys: Array of key parser types (array or map)
    ///   - value: value to add to leaf node
    private func addValue(keys: ArraySlice<KeyParser.KeyType>, value: NodeValue, keyMapping: KeyMapping) throws {
        /// function for create `URLEncodedFormNode` from `KeyParser.Key.Type`
        func createNode(from key: KeyParser.KeyType) -> URLEncodedFormNode {
            switch key {
            case .array:
                return .array(.init())
            case .map:
                return .map(.init(keyMapping: keyMapping))
            }
        }

        // get key and remove from list
        let keyType = keys.first
        let keys = keys.dropFirst()

        switch (self, keyType) {
        case (.map(let map), .map(let key)):
            // Keys are stored exactly as received; KeyMapping is applied at
            // lookup time for property keys only, mirroring the encoder's
            // dictionary-key exemption in `Map.addChild` (audit m22).
            let key = String(key)
            if keys.count == 0 {
                guard map.values[key] == nil else { throw Error.failedToDecode() }
                map.values[key] = .leaf(value)
            } else {
                if let node = map.values[key] {
                    try node.addValue(keys: keys, value: value, keyMapping: keyMapping)
                } else {
                    let node = createNode(from: keys.first!)
                    map.values[key] = node
                    try node.addValue(keys: keys, value: value, keyMapping: keyMapping)
                }
            }
        case (.array(let array), .array):
            if keys.count == 0 {
                array.values.append(.leaf(value))
            } else if case .map = keys.first {
                // Nested arrays inside array elements (`a[][k][]…`) cannot be
                // grouped unambiguously (consecutive appends to the same
                // array are indistinguishable from a new element), so reject
                // loudly instead of mis-grouping (verification round, m23).
                guard !keys.contains(where: { if case .array = $0 { return true } else { return false } }) else {
                    throw Error.notSupported
                }
                // `a[][k]…` (audit m23): the encoder writes array-of-map
                // elements as one run of pairs per element, so a pair fills
                // the trailing map element until its key path collides —
                // which starts the next element (Rails-style grouping).
                if case .some(.map(let last)) = array.values.last,
                   !last.hasValue(at: keys) {
                    try URLEncodedFormNode.map(last).addValue(keys: keys, value: value, keyMapping: keyMapping)
                } else {
                    let element = Map(keyMapping: keyMapping)
                    array.values.append(.map(element))
                    try URLEncodedFormNode.map(element).addValue(keys: keys, value: value, keyMapping: keyMapping)
                }
            } else {
                // arrays directly inside arrays (`a[][]`) stay unsupported
                throw Error.notSupported
            }
        default:
            throw Error.failedToDecode()
        }
    }

    /// Create URL encoded string from node
    /// - Parameter prefix: Prefix for string
    /// - Returns: URL encoded string
    private func encode(_ prefix: String) -> String {
        switch self {
        case .leaf(let string):
            return string.map { "\(prefix)=\($0.percentEncoded)" } ?? "\(prefix)"
        case .array(let array):
            return array.values.map {
                $0.encode("\(prefix)%5B%5D")
            }.joined(separator: "&")
        case .map(let map):
            if prefix.count == 0 {
                return map.values.map {
                    $0.value.encode(Self.percentEncode($0.key))
                }
                .filter { !$0.isEmpty }
                .joined(separator: "&")
            } else {
                return map.values.map {
                    $0.value.encode("\(prefix)%5B\(Self.percentEncode($0.key))%5D")
                }
                .filter { !$0.isEmpty }
                .joined(separator: "&")
            }
        }
    }

    /// Percent encode a key the same way values are encoded, including the
    /// `[` and `]` used for array/nested keys which are reserved per RFC 3986.
    private static func percentEncode(_ key: String) -> String {
        key.addingPercentEncoding(withAllowedCharacters: URLEncodedForm.unreservedCharacters) ?? key
    }

    struct NodeValue: Equatable {
        /// string value of node (with percent encoding removed)
        let value: String

        init(_ value: any LosslessStringConvertible) {
            self.value = String(describing: value)
        }

        init?(percentEncoded value: String) {
            guard let value = value.removingPercentEncoding else { return nil }
            self.value = value
        }

        var percentEncoded: String {
            return self.value.addingPercentEncoding(withAllowedCharacters: URLEncodedForm.unreservedCharacters) ?? self.value
        }

        static func == (lhs: URLEncodedFormNode.NodeValue, rhs: URLEncodedFormNode.NodeValue) -> Bool {
            lhs.value == rhs.value
        }
    }

    final class Map: Equatable {
        var values: [String: URLEncodedFormNode]
        let keyMapping: KeyMapping
        
        init(keyMapping: KeyMapping) {
            self.values = [:]
            self.keyMapping = keyMapping
        }

        func addChild<Key: CodingKey>(key: Key, value: URLEncodedFormNode) {
            var key = key.stringValue

            // Special case encoding dictionary keys. `JSONEncoder` does not map
            // keys of dictionaries.
            let isDictionary = "\(Key.self)" == "_DictionaryCodingKey"
            if !isDictionary {
                key = keyMapping.encode(key)
            }

            self.values[key] = value
        }

        static func == (lhs: URLEncodedFormNode.Map, rhs: URLEncodedFormNode.Map) -> Bool {
            lhs.values == rhs.values
        }

        /// Whether a leaf (or any node) already exists at the given `.map`
        /// key path — used to detect the element boundary in `a[][k]` input
        /// (audit m23).
        func hasValue(at keys: ArraySlice<KeyParser.KeyType>) -> Bool {
            guard case .map(let key)? = keys.first else { return true }
            guard let child = self.values[String(key)] else { return false }
            let rest = keys.dropFirst()
            if rest.isEmpty { return true }
            if case .map(let childMap) = child { return childMap.hasValue(at: rest) }
            return true
        }
    }

    final class Array: Equatable {
        var values: [URLEncodedFormNode]
        init(values: [URLEncodedFormNode] = []) {
            self.values = values
        }

        func addChild(value: URLEncodedFormNode) {
            self.values.append(value)
        }

        static func == (lhs: URLEncodedFormNode.Array, rhs: URLEncodedFormNode.Array) -> Bool {
            lhs.values == rhs.values
        }
    }
}

/// Parse URL encoded key
enum KeyParser {
    enum KeyType: Equatable { case map(Substring), array }

    static func parse(_ key: String) -> [KeyType]? {
        var index = key.startIndex
        var values: [KeyType] = []

        guard let bracketIndex = key.firstIndex(of: "[") else {
            index = key.endIndex
            return [.map(key[...])]
        }
        values.append(.map(key[..<bracketIndex]))
        index = bracketIndex

        while index != key.endIndex {
            guard key[index] == "[" else { return nil }
            index = key.index(after: index)
            // an open bracket is unexpected
            guard index != key.endIndex else { return nil }
            if key[index] == "]" {
                values.append(.array)
                index = key.index(after: index)
            } else {
                // an open bracket is unexpected
                guard let bracketIndex = key[index...].firstIndex(of: "]") else { return nil }
                values.append(.map(key[index..<bracketIndex]))
                index = bracketIndex
                index = key.index(after: index)
            }
        }
        return values
    }
}
