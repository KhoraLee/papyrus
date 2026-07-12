import Foundation

/// Extracts `(name, Part)` pairs from the top-level keyed fields of an
/// arbitrary `Encodable` (upstream #62 (ii): `@Multipart` +
/// `Body<SomeStruct>`). Each field is classified exactly like the
/// field-enumeration path (`Part.converting`): `Part` passes through,
/// strings/scalars become text parts, `Data` becomes octet-stream, any
/// other `Encodable` is JSON-encoded — nesting below the top level is
/// absorbed into the JSON rule, never field-recursed. Field order follows
/// encoding order (declaration order for synthesized `Codable`).
///
/// Non-keyed top levels (scalars, arrays) and custom `encode(to:)`
/// implementations that open nested containers directly are unsupported:
/// the error is stashed during the non-throwing container callbacks and
/// thrown when extraction finishes. PoC gate 2026-07-13: 4/4 cases passed
/// in a scratch consumer before this port.
final class MultipartFieldExtractor: Encoder {
    var codingPath: [any CodingKey] = []
    var userInfo: [CodingUserInfoKey: Any] = [:]

    private var parts: [(name: String, part: Part)] = []
    // Encoder's container-vending methods can't throw; errors found there
    // are stashed and surfaced after encode(to:) returns.
    private var stashedError: PapyrusError?

    static func extract<E: Encodable>(_ value: E) throws -> [(name: String, part: Part)] {
        let extractor = MultipartFieldExtractor()
        try value.encode(to: extractor)
        if let error = extractor.stashedError {
            throw error
        }

        return extractor.parts
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        KeyedEncodingContainer(FieldContainer(extractor: self))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        stashedError = PapyrusError("`MultipartEncoder` requires a keyed top-level value (a struct or dictionary of named fields); got an array. Encode each part as a named field instead.")
        return SwallowingUnkeyedContainer(extractor: self)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer {
        // Not an error yet: `RequestBuilder.setBody` wraps the body in
        // `ContentValue`, which encodes the real value through a
        // single-value container — the container below unwraps one wrapper
        // level and only rejects actual scalars.
        UnwrappingSingleValueContainer(extractor: self)
    }

    private func append(_ name: String, _ part: Part) {
        parts.append((name, part))
    }

    private func stashNestedContainerError() {
        stashedError = PapyrusError("Custom `encode(to:)` implementations that open nested containers are not supported by `MultipartEncoder`; encode the value as a named property instead.")
    }

    // MARK: - Containers

    private struct FieldContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
        let extractor: MultipartFieldExtractor
        var codingPath: [any CodingKey] { extractor.codingPath }

        private func appendText(_ text: String, _ key: Key) {
            extractor.append(key.stringValue, Part(data: Data(text.utf8)))
        }

        // A nil optional means "skip the field", mirroring addField's
        // nil-skip convention.
        mutating func encodeNil(forKey key: Key) throws {}

        mutating func encode(_ value: Bool, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: String, forKey key: Key) throws { appendText(value, key) }
        mutating func encode(_ value: Double, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: Float, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: Int, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: Int8, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: Int16, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: Int32, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: Int64, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: UInt, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: UInt8, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: UInt16, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: UInt32, forKey key: Key) throws { appendText(value.description, key) }
        mutating func encode(_ value: UInt64, forKey key: Key) throws { appendText(value.description, key) }

        mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
            // The interception point (`value as? Part` inside
            // Part.converting) — the standard custom-encoder pattern for
            // special-casing types, like JSONEncoder does for Date/Data.
            extractor.append(key.stringValue, try Part.converting(value))
        }

        mutating func nestedContainer<NestedKey: CodingKey>(
            keyedBy keyType: NestedKey.Type, forKey key: Key
        ) -> KeyedEncodingContainer<NestedKey> {
            extractor.stashNestedContainerError()
            return KeyedEncodingContainer(FieldContainer<NestedKey>(extractor: extractor))
        }

        mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
            extractor.stashNestedContainerError()
            return SwallowingUnkeyedContainer(extractor: extractor)
        }

        mutating func superEncoder() -> any Encoder {
            extractor.stashNestedContainerError()
            return extractor
        }

        mutating func superEncoder(forKey key: Key) -> any Encoder {
            extractor.stashNestedContainerError()
            return extractor
        }
    }

    /// Discards everything — only reached after an error was stashed.
    private struct SwallowingUnkeyedContainer: UnkeyedEncodingContainer {
        let extractor: MultipartFieldExtractor
        var codingPath: [any CodingKey] { extractor.codingPath }
        var count: Int = 0

        mutating func encodeNil() throws {}
        mutating func encode<T: Encodable>(_ value: T) throws {}
        mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
            KeyedEncodingContainer(FieldContainer<NestedKey>(extractor: extractor))
        }
        mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
            SwallowingUnkeyedContainer(extractor: extractor)
        }
        mutating func superEncoder() -> any Encoder { extractor }
    }

    /// Unwraps single-value wrappers (`ContentValue`) by re-dispatching the
    /// wrapped value to the extractor; genuine scalars are rejected.
    private struct UnwrappingSingleValueContainer: SingleValueEncodingContainer {
        let extractor: MultipartFieldExtractor
        var codingPath: [any CodingKey] { extractor.codingPath }

        private func rejection() -> PapyrusError {
            PapyrusError("`MultipartEncoder` requires a keyed top-level value (a struct or dictionary of named fields); got a single value.")
        }

        mutating func encodeNil() throws { throw rejection() }
        mutating func encode(_ value: Bool) throws { throw rejection() }
        mutating func encode(_ value: String) throws { throw rejection() }
        mutating func encode(_ value: Double) throws { throw rejection() }
        mutating func encode(_ value: Float) throws { throw rejection() }
        mutating func encode(_ value: Int) throws { throw rejection() }
        mutating func encode(_ value: Int8) throws { throw rejection() }
        mutating func encode(_ value: Int16) throws { throw rejection() }
        mutating func encode(_ value: Int32) throws { throw rejection() }
        mutating func encode(_ value: Int64) throws { throw rejection() }
        mutating func encode(_ value: UInt) throws { throw rejection() }
        mutating func encode(_ value: UInt8) throws { throw rejection() }
        mutating func encode(_ value: UInt16) throws { throw rejection() }
        mutating func encode(_ value: UInt32) throws { throw rejection() }
        mutating func encode(_ value: UInt64) throws { throw rejection() }

        mutating func encode<T: Encodable>(_ value: T) throws {
            // A bare Part has no field name to frame under.
            if value is Part {
                throw rejection()
            }

            // Unwrap one level: ContentValue (and any similar wrapper)
            // forwards the real value here; recursion terminates at
            // primitives, which reject above.
            try value.encode(to: extractor)
        }
    }
}
