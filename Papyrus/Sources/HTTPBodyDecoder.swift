import Foundation

public protocol HTTPBodyDecoder: KeyMappable {
    func decode<D: Decodable>(_ type: D.Type, from: Data) throws -> D
}

// MARK: application/json

extension HTTPBodyDecoder where Self == JSONDecoder {
    public static func json(_ decoder: JSONDecoder = JSONDecoder()) -> Self {
        decoder
    }
}

extension JSONDecoder: HTTPBodyDecoder {
    /// Returns a copy of this decoder with the mapping's key strategy.
    ///
    /// > Important: `JSONDecoder` **subclasses** cannot be copied, so the
    /// > mapping is applied to the receiver in place — see the matching note
    /// > on `JSONEncoder.with(keyMapping:)` for the aliasing, sharing, and
    /// > nil-revert consequences. Plain `JSONDecoder` instances are
    /// > unaffected — a fresh copy is returned.
    public func with(keyMapping: KeyMapping) -> Self {
        guard let new = JSONDecoder() as? Self else {
            // A JSONDecoder subclass can't be recreated generically (no
            // required initializer), and force-casting trapped (audit m6).
            // Apply the mapping to the receiver in place instead — reference
            // semantics — preserving the subclass's decoding behavior. Note:
            // because this mutates the receiver, clearing the KeyMapping
            // later cannot restore a subclass's original strategy (pinned in
            // KeyMappingTests).
            keyDecodingStrategy = keyMapping.jsonDecodingStrategy
            return self
        }

        new.userInfo = userInfo
        new.dataDecodingStrategy = dataDecodingStrategy
        new.dateDecodingStrategy = dateDecodingStrategy
        new.nonConformingFloatDecodingStrategy = nonConformingFloatDecodingStrategy
#if canImport(FoundationNetworking)
// swift-corelibs-foundation's JSONDecoder doesn't have these properties.
#else
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *) {
            new.assumesTopLevelDictionary = assumesTopLevelDictionary
            new.allowsJSON5 = allowsJSON5
        }
#endif
        new.keyDecodingStrategy = keyMapping.jsonDecodingStrategy
        return new
    }
}

// MARK: application/x-www-form-urlencoded

extension HTTPBodyDecoder where Self == URLEncodedFormDecoder {
    public static func urlForm(_ decoder: URLEncodedFormDecoder = URLEncodedFormDecoder()) -> Self {
        decoder
    }
}

extension URLEncodedFormDecoder: HTTPBodyDecoder {
    public func decode<D: Decodable>(_ type: D.Type, from data: Data) throws -> D {
        let string = String(decoding: data, as: UTF8.self)
        return try decode(type, from: string)
    }

    public func with(keyMapping: KeyMapping) -> Self {
        var copy = self
        copy.keyMapping = keyMapping
        return copy
    }
}
