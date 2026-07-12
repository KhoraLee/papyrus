import Foundation

public protocol HTTPBodyEncoder: KeyMappable {
    var contentType: String { get }
    func encode<E: Encodable>(_ value: E) throws -> Data
}

// MARK: application/json

extension HTTPBodyEncoder where Self == JSONEncoder {
    public static func json(_ encoder: JSONEncoder = JSONEncoder()) -> Self {
        encoder
    }
}

extension JSONEncoder: HTTPBodyEncoder {
    public var contentType: String { "application/json" }

    /// Returns a copy of this encoder with the mapping's key strategy.
    ///
    /// > Important: `JSONEncoder` **subclasses** cannot be copied, so the
    /// > mapping is applied to the receiver in place (reference semantics).
    /// > Consequences for subclass instances: the change is visible through
    /// > every `RequestBuilder` copy and every other owner of the same
    /// > instance; clearing the `KeyMapping` later cannot restore the
    /// > original strategy; and sharing one mutable subclass instance across
    /// > providers/endpoints that use different `KeyMapping`s is unsupported
    /// > (last mapping wins, and concurrent encodes race). Plain
    /// > `JSONEncoder` instances are unaffected — a fresh copy is returned.
    public func with(keyMapping: KeyMapping) -> Self {
        guard let new = JSONEncoder() as? Self else {
            // A JSONEncoder subclass can't be recreated generically (no
            // required initializer), and force-casting trapped (audit m6).
            // Apply the mapping to the receiver in place instead — reference
            // semantics — preserving the subclass's encoding behavior. Note:
            // because this mutates the receiver, clearing the KeyMapping
            // later cannot restore a subclass's original strategy (pinned in
            // KeyMappingTests).
            keyEncodingStrategy = keyMapping.jsonEncodingStrategy
            return self
        }

        new.userInfo = userInfo
        new.dataEncodingStrategy = dataEncodingStrategy
        new.dateEncodingStrategy = dateEncodingStrategy
        new.nonConformingFloatEncodingStrategy = nonConformingFloatEncodingStrategy
        new.outputFormatting = outputFormatting
        new.keyEncodingStrategy = keyMapping.jsonEncodingStrategy
        return new
    }
}

// MARK: application/x-www-form-urlencoded

extension HTTPBodyEncoder where Self == URLEncodedFormEncoder {
    public static func urlForm(_ encoder: URLEncodedFormEncoder = URLEncodedFormEncoder()) -> Self {
        encoder
    }
}

extension URLEncodedFormEncoder: HTTPBodyEncoder {
    public var contentType: String { "application/x-www-form-urlencoded" }

    public func encode<E: Encodable>(_ value: E) throws -> Data {
        let string: String = try encode(value)
        guard let data = string.data(using: .utf8) else {
            throw PapyrusError("URLEncoded string wasn't convertible to utf8 data.")
        }

        return data
    }

    public func with(keyMapping: KeyMapping) -> Self {
        var copy = self
        copy.keyMapping = keyMapping
        return copy
    }
}

// MARK: multipart/form-data

extension HTTPBodyEncoder where Self == MultipartEncoder {
    public static func multipart(_ encoder: MultipartEncoder = MultipartEncoder()) -> Self {
        encoder
    }
}
