import XCTest
@testable import Papyrus

/// Tests for `URLEncodedFormDecoder`: characterization pins plus contracts
/// and encode→decode round-trips. Items marked "fixed" or "contract" with a
/// 2026-07-12 date are deliberate behavior; the remaining NOTEs document
/// quirks as-is without endorsing them.
final class URLEncodedFormDecoderTests: XCTestCase {

    // MARK: Flat structs

    func testFlatStructScalars() throws {
        let decoder = URLEncodedFormDecoder()
        let decoded = try decoder.decode(FlatScalars.self, from: "name=Alice&age=30&weight=61.5&admin=true")
        XCTAssertEqual(decoded, FlatScalars(name: "Alice", age: 30, weight: 61.5, admin: true))
    }

    func testBoolAcceptsOnlyLowercaseTrueFalseLiterals() throws {
        // NOTE: current behavior — audit m8: Bool parsing uses Bool(String),
        // so "1"/"0"/"True" are all rejected with dataCorrupted.
        let decoder = URLEncodedFormDecoder()
        XCTAssertTrue(try decoder.decode(BoolBox.self, from: "flag=true").flag)
        XCTAssertFalse(try decoder.decode(BoolBox.self, from: "flag=false").flag)

        XCTAssertThrowsError(try decoder.decode(BoolBox.self, from: "flag=1")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Expected Bool")
        }
        XCTAssertThrowsError(try decoder.decode(BoolBox.self, from: "flag=True"))
    }

    // MARK: Optionals and missing keys

    func testMissingOptionalFieldDecodesAsNil() throws {
        let decoder = URLEncodedFormDecoder()
        let decoded = try decoder.decode(OptionalFields.self, from: "name=x")
        XCTAssertEqual(decoded.name, "x")
        XCTAssertNil(decoded.age)
    }

    func testMissingRequiredKeyThrowsKeyNotFound() throws {
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode(FlatScalars.self, from: "name=Alice")) { error in
            guard case DecodingError.keyNotFound = error else {
                return XCTFail("Expected DecodingError.keyNotFound, got \(error)")
            }
        }
    }

    func testEmptyValueDecodesAsEmptyString() throws {
        // "s=" yields an empty string, and Optional("") rather than nil.
        let decoder = URLEncodedFormDecoder()
        XCTAssertEqual(try decoder.decode(StringBox.self, from: "s=").s, "")
        XCTAssertEqual(try decoder.decode(OptionalStringBox.self, from: "s=").s, "")
    }

    func testEmptyInputDecodesStructOfOptionals() throws {
        let decoder = URLEncodedFormDecoder()
        let decoded = try decoder.decode(OptionalFields.self, from: "")
        XCTAssertNil(decoded.name)
        XCTAssertNil(decoded.age)
        XCTAssertEqual(try decoder.decode([String: String].self, from: ""), [:])
    }

    // MARK: Type mismatch errors

    func testTypeMismatchThrowsDataCorruptedWithTypeName() throws {
        // NOTE: current behavior — numeric mismatches throw
        // DecodingError.dataCorrupted (not .typeMismatch) with a bare
        // "Expected <Type>" message.
        let decoder = URLEncodedFormDecoder()

        XCTAssertThrowsError(try decoder.decode(IntBox.self, from: "age=abc")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Expected Int")
        }

        // Fractional strings are not truncated for Int.
        XCTAssertThrowsError(try decoder.decode(IntBox.self, from: "age=1.5"))

        XCTAssertThrowsError(try decoder.decode(UIntBox.self, from: "n=-1")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Expected UInt")
        }

        XCTAssertThrowsError(try decoder.decode(DoubleBox.self, from: "x=abc")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Expected Double")
        }
    }

    func testNestedUnkeyedContainerOnNonArrayNodeSaysExpectedAnArray() throws {
        // nestedUnkeyedContainer expects an ARRAY node; when it finds
        // something else the error must say so (not "Expected a dictionary").
        let decoder = URLEncodedFormDecoder()

        // Keyed container variant: "items" is a leaf, not an array.
        XCTAssertThrowsError(try decoder.decode(NestedUnkeyedProbe.self, from: "items=1")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Expected an array")
        }

        // Unkeyed container variant: the array element is a leaf, not an array.
        XCTAssertThrowsError(try decoder.decode(NestedUnkeyedInArrayProbe.self, from: "items%5B%5D=1")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Expected an array")
        }
    }

    func testDecodingScalarFieldFromArrayNodeThrows() throws {
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode(IntBox.self, from: "age%5B%5D=1")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Expect value not array or dictionary")
        }
    }

    func testTopLevelScalarDecodeThrows() throws {
        // The parser always produces a top-level map; "42" has no "=" so it
        // is ignored and Int decoding fails on the empty map.
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode(Int.self, from: "42")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Expect value not array or dictionary")
        }
    }

    // MARK: Parser quirks

    func testRepeatedKeysThrow() throws {
        // NOTE: current behavior — audit m8: repeated keys ("a=1&a=2") are
        // unsupported and throw an internal URLEncodedFormNode.Error rather
        // than accumulating values or keeping first/last.
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode([String: String].self, from: "a=1&a=2")) { error in
            guard case URLEncodedFormNode.Error.failedToDecode = error else {
                return XCTFail("Expected URLEncodedFormNode.Error.failedToDecode, got \(error)")
            }
        }
    }

    func testPairWithoutEqualsIsIgnored() throws {
        // NOTE: current behavior — audit m8: a pair with no "=" ("flag") is
        // silently dropped, so the key is treated as absent.
        let decoder = URLEncodedFormDecoder()
        let decoded = try decoder.decode(FlagAndName.self, from: "flag&name=x")
        XCTAssertNil(decoded.flag)
        XCTAssertEqual(decoded.name, "x")
    }

    func testPlusDecodesAsSpaceInKeysAndValues() throws {
        let decoder = URLEncodedFormDecoder()
        XCTAssertEqual(try decoder.decode(StringBox.self, from: "s=a+b").s, "a b")

        // "+" converts to a space in KEYS the same way it does in values.
        XCTAssertEqual(try decoder.decode([String: String].self, from: "a+b=c+d"), ["a b": "c d"])

        // A percent-encoded plus ("%2B") stays a literal "+" in both.
        XCTAssertEqual(try decoder.decode([String: String].self, from: "a%2Bb=c%2Bd"), ["a+b": "c+d"])
    }

    func testPercentEncodedKeysAndValuesAreDecoded() throws {
        let decoder = URLEncodedFormDecoder()
        let decoded = try decoder.decode([String: String].self, from: "hello%20world=a%20b%26c")
        XCTAssertEqual(decoded, ["hello world": "a b&c"])
    }

    func testValueMayContainUnencodedEquals() throws {
        // NOTE: current behavior — only the first "=" splits key from value.
        let decoder = URLEncodedFormDecoder()
        XCTAssertEqual(try decoder.decode([String: String].self, from: "a=b=c"), ["a": "b=c"])
    }

    func testMalformedBracketKeyThrows() throws {
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode([String: String].self, from: "a%5B=1")) { error in
            guard case URLEncodedFormNode.Error.failedToDecode = error else {
                return XCTFail("Expected URLEncodedFormNode.Error.failedToDecode, got \(error)")
            }
        }
    }

    // MARK: Arrays and nesting

    func testArrayDecodingBracketNotation() throws {
        let decoder = URLEncodedFormDecoder()
        // Literal and percent-encoded brackets are both accepted.
        XCTAssertEqual(try decoder.decode(IntItems.self, from: "items[]=1&items[]=2").items, [1, 2])
        XCTAssertEqual(try decoder.decode(IntItems.self, from: "items%5B%5D=1&items%5B%5D=2").items, [1, 2])
    }

    func testNestedStructDecoding() throws {
        let decoder = URLEncodedFormDecoder()
        XCTAssertEqual(try decoder.decode(HasAddress.self, from: "address[city]=NYC").address.city, "NYC")
        XCTAssertEqual(try decoder.decode(HasAddress.self, from: "address%5Bcity%5D=NYC").address.city, "NYC")
    }

    func testMapsInsideArraysDecode() throws {
        // m23 (fixed 2026-07-12): "items[][name]=a" — the shape the encoder
        // itself produces for [struct] — now decodes. A repeated key path in
        // the trailing element starts the next element.
        let decoder = URLEncodedFormDecoder()
        XCTAssertEqual(
            try decoder.decode(TagItems.self, from: "items[][name]=a").items.map(\.name),
            ["a"]
        )
        XCTAssertEqual(
            try decoder.decode(TagItems.self, from: "items[][name]=a&items[][name]=b").items.map(\.name),
            ["a", "b"]
        )
    }

    func testMultiFieldMapsInsideArraysGroupByKeyCollision() throws {
        // m23: multi-property elements — pairs fill the trailing element
        // until a key repeats.
        struct Pair: Decodable, Equatable { let a: String; let b: String }
        struct Box: Decodable { let items: [Pair] }
        let decoder = URLEncodedFormDecoder()
        let decoded = try decoder.decode(Box.self, from: "items[][a]=1&items[][b]=2&items[][a]=3&items[][b]=4")
        XCTAssertEqual(decoded.items, [Pair(a: "1", b: "2"), Pair(a: "3", b: "4")])
    }

    func testColumnOrderedMapsInsideArraysDoNotGroup() throws {
        // m23 pinned limitation: grouping is order-sensitive by design — it
        // matches the encoder's row-order output (all pairs of element 1,
        // then element 2, …). Column-ordered input (all `a`s then all `b`s,
        // which our encoder never produces) mis-groups and surfaces as a
        // DecodingError instead of silently wrong data.
        struct Pair: Decodable, Equatable { let a: String; let b: String }
        struct Box: Decodable { let items: [Pair] }
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(
            try decoder.decode(Box.self, from: "items[][a]=1&items[][a]=3&items[][b]=2&items[][b]=4")
        ) { error in
            XCTAssertTrue(error is DecodingError, "Expected DecodingError, got \(error)")
        }
    }

    func testCustomKeyMappingLooksUpPropertiesViaEncodeMapper() throws {
        // m22 pinned semantics: property lookup uses the `to` (encode) mapper
        // — symmetric with what the encoder writes — even when `to`/`from`
        // are not inverses. The `from` mapper only reconstructs allKeys.
        struct P: Decodable, Equatable { let foo: String }
        let mapping = KeyMapping.custom(to: { $0 + "_" }, from: { "_" + $0 })
        let decoder = URLEncodedFormDecoder(keyMapping: mapping)
        XCTAssertEqual(try decoder.decode(P.self, from: "foo_=x"), P(foo: "x"))
    }

    func testNestedArraysInsideArrayElementsThrowInsteadOfMisGrouping() throws {
        // Verification round (m23 limitation): the encoder emits
        // `items[][tags][]=…` for array-typed fields of array elements, but
        // grouping that form is ambiguous (consecutive appends vs. a new
        // element). It must fail loudly — silent mis-grouping was a
        // regression risk over the old blanket notSupported.
        struct Item: Codable, Equatable { let name: String; let tags: [Int] }
        struct Box: Codable { let items: [Item] }
        let encoder = URLEncodedFormEncoder()
        let wire: String = try encoder.encode(Box(items: [Item(name: "x", tags: [1, 2])]))
        XCTAssertTrue(wire.contains("%5Btags%5D%5B%5D"), wire)

        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode(Box.self, from: wire)) { error in
            guard case URLEncodedFormNode.Error.notSupported = error else {
                return XCTFail("Expected notSupported, got \(error)")
            }
        }
    }

    func testExplicitCodingKeysRawValueStillMatchesUnderKeyMapping() throws {
        // Verification round (m22): explicit CodingKeys raw values carry the
        // wire form verbatim — the lookup falls back to the raw stringValue
        // when the mapped form misses, so `case id = "ID"` keeps decoding
        // "ID=5" under .snakeCase (as it did before m22).
        struct P: Decodable, Equatable {
            let id: Int
            enum CodingKeys: String, CodingKey { case id = "ID" }
        }
        let decoder = URLEncodedFormDecoder(keyMapping: .snakeCase)
        XCTAssertEqual(try decoder.decode(P.self, from: "ID=5"), P(id: 5))
    }

    func testArraysInsideArraysAreNotSupported() throws {
        // Out of scope by decision (m8/m23 non-goals): `a[][]` has no encoder
        // counterpart and stays a clear error.
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode(IntItems.self, from: "items[][]=1")) { error in
            guard case URLEncodedFormNode.Error.notSupported = error else {
                return XCTFail("Expected URLEncodedFormNode.Error.notSupported, got \(error)")
            }
        }
    }

    // MARK: KeyMapping

    func testSnakeCaseKeyMapping() throws {
        let decoder = URLEncodedFormDecoder(keyMapping: .snakeCase)
        let decoded = try decoder.decode(Name.self, from: "first_name=John&last_name=Doe")
        XCTAssertEqual(decoded, Name(firstName: "John", lastName: "Doe"))
    }

    func testSnakeCaseKeyMappingExemptsDictionaryKeys() throws {
        // m22 (fixed 2026-07-12): dictionary keys are user data, not schema —
        // the decoder now exempts them from KeyMapping exactly like the
        // encoder does, so dictionaries round-trip.
        let decoder = URLEncodedFormDecoder(keyMapping: .snakeCase)
        XCTAssertEqual(try decoder.decode([String: String].self, from: "foo_bar=x"), ["foo_bar": "x"])
    }

    func testSnakeCaseDictionaryRoundTrip() throws {
        // m22: what the encoder writes, the decoder reads back unchanged.
        let encoder = URLEncodedFormEncoder(keyMapping: .snakeCase)
        let decoder = URLEncodedFormDecoder(keyMapping: .snakeCase)
        let original = ["max_retries": "3", "someKey": "v"]
        let encoded: String = try encoder.encode(original)
        XCTAssertEqual(try decoder.decode([String: String].self, from: encoded), original)
    }

    // MARK: Date strategies

    func testDateSecondsSince1970() throws {
        let decoder = URLEncodedFormDecoder(dateDecodingStrategy: .secondsSince1970)
        XCTAssertEqual(try decoder.decode(DateBox.self, from: "d=1000").d, Date(timeIntervalSince1970: 1000))
        // The ".0"-suffixed form the encoder produces (audit m9) also parses.
        XCTAssertEqual(try decoder.decode(DateBox.self, from: "d=1000.0").d, Date(timeIntervalSince1970: 1000))
    }

    func testDateMillisecondsSince1970() throws {
        let decoder = URLEncodedFormDecoder(dateDecodingStrategy: .millisecondsSince1970)
        XCTAssertEqual(try decoder.decode(DateBox.self, from: "d=1000000").d, Date(timeIntervalSince1970: 1000))
    }

    func testDateISO8601() throws {
        let decoder = URLEncodedFormDecoder(dateDecodingStrategy: .iso8601)
        XCTAssertEqual(
            try decoder.decode(DateBox.self, from: "d=1970-01-01T00%3A00%3A00Z").d,
            Date(timeIntervalSince1970: 0)
        )
        // Unencoded colons also parse.
        XCTAssertEqual(
            try decoder.decode(DateBox.self, from: "d=1970-01-01T00:00:00Z").d,
            Date(timeIntervalSince1970: 0)
        )
        XCTAssertThrowsError(try decoder.decode(DateBox.self, from: "d=not-a-date")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Invalid date format")
        }
    }

    func testDateFormatted() throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let decoder = URLEncodedFormDecoder(dateDecodingStrategy: .formatted(formatter))
        XCTAssertEqual(try decoder.decode(DateBox.self, from: "d=1970-01-01").d, Date(timeIntervalSince1970: 0))
    }

    func testDateDeferredToDate() throws {
        // Default strategy reads a Double of timeIntervalSinceReferenceDate.
        let decoder = URLEncodedFormDecoder()
        XCTAssertEqual(
            try decoder.decode(DateBox.self, from: "d=1000.0").d,
            Date(timeIntervalSinceReferenceDate: 1000)
        )
    }

    func testDateCustomStrategy() throws {
        let decoder = URLEncodedFormDecoder(dateDecodingStrategy: .custom { decoder in
            let container = try decoder.singleValueContainer()
            let seconds = try container.decode(Double.self)
            return Date(timeIntervalSince1970: seconds)
        })
        XCTAssertEqual(try decoder.decode(DateBox.self, from: "d=42").d, Date(timeIntervalSince1970: 42))
    }

    // MARK: Data

    func testDataDecodesFromBase64() throws {
        let decoder = URLEncodedFormDecoder()
        XCTAssertEqual(try decoder.decode(DataBox.self, from: "d=AQID").d, Data([1, 2, 3]))
    }

    func testInvalidBase64DataThrows() throws {
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode(DataBox.self, from: "d=not-base64!")) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected DecodingError.dataCorrupted, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "Encountered Data is not valid Base64.")
        }
    }

    // MARK: Round trips

    func testRoundTripFlatAndNested() throws {
        let encoder = URLEncodedFormEncoder()
        let decoder = URLEncodedFormDecoder()
        let original = Person(
            name: "Alice",
            age: 30,
            weight: 61.5,
            admin: true,
            nickname: "Al",
            tags: ["swift", "http"],
            address: Address(city: "NYC")
        )
        let encoded: String = try encoder.encode(original)
        let decoded = try decoder.decode(Person.self, from: encoded)
        XCTAssertEqual(decoded, original)
    }

    func testRoundTripNilOptional() throws {
        let encoder = URLEncodedFormEncoder()
        let decoder = URLEncodedFormDecoder()
        let original = Person(
            name: "Bob",
            age: 41,
            weight: 80,
            admin: false,
            nickname: nil,
            tags: ["x"],
            address: Address(city: "LA")
        )
        let encoded: String = try encoder.encode(original)
        let decoded = try decoder.decode(Person.self, from: encoded)
        XCTAssertEqual(decoded, original)
    }

    func testRoundTripReservedCharacters() throws {
        let encoder = URLEncodedFormEncoder()
        let decoder = URLEncodedFormDecoder()
        let original = StringBox(s: "a b&c=d+e/f?g#h~i")
        let encoded: String = try encoder.encode(original)
        let decoded = try decoder.decode(StringBox.self, from: encoded)
        XCTAssertEqual(decoded.s, original.s)
    }

    func testRoundTripDictionaryWithReservedCharacterKeys() throws {
        let encoder = URLEncodedFormEncoder()
        let decoder = URLEncodedFormDecoder()
        let original = ["a key&": "a value+"]
        let encoded: String = try encoder.encode(original)
        let decoded = try decoder.decode([String: String].self, from: encoded)
        XCTAssertEqual(decoded, original)
    }

    func testRoundTripSnakeCase() throws {
        let encoder = URLEncodedFormEncoder(keyMapping: .snakeCase)
        let decoder = URLEncodedFormDecoder(keyMapping: .snakeCase)
        let original = Name(firstName: "John", lastName: "Doe")
        let encoded: String = try encoder.encode(original)
        let decoded = try decoder.decode(Name.self, from: encoded)
        XCTAssertEqual(decoded, original)
    }

    func testRoundTripDates() throws {
        let date = Date(timeIntervalSince1970: 1234567890)

        let strategies: [(URLEncodedFormEncoder.DateEncodingStrategy, URLEncodedFormDecoder.DateDecodingStrategy)] = [
            (.deferredToDate, .deferredToDate),
            (.secondsSince1970, .secondsSince1970),
            (.millisecondsSince1970, .millisecondsSince1970),
            (.iso8601, .iso8601),
        ]
        for (encoding, decoding) in strategies {
            let encoder = URLEncodedFormEncoder(dateEncodingStrategy: encoding)
            let decoder = URLEncodedFormDecoder(dateDecodingStrategy: decoding)
            let encoded: String = try encoder.encode(DateBox(d: date))
            let decoded = try decoder.decode(DateBox.self, from: encoded)
            XCTAssertEqual(decoded.d, date, "Round trip failed for \(encoding)")
        }
    }

    func testRoundTripData() throws {
        let encoder = URLEncodedFormEncoder()
        let decoder = URLEncodedFormDecoder()
        let original = DataBox(d: Data([0xFB, 0xEF]))
        let encoded: String = try encoder.encode(original)
        let decoded = try decoder.decode(DataBox.self, from: encoded)
        XCTAssertEqual(decoded.d, original.d)
    }
}

// MARK: - Fixtures

private struct FlatScalars: Codable, Equatable {
    let name: String
    let age: Int
    let weight: Double
    let admin: Bool
}

private struct BoolBox: Decodable {
    let flag: Bool
}

private struct OptionalFields: Decodable {
    let name: String?
    let age: Int?
}

private struct StringBox: Codable {
    let s: String
}

private struct OptionalStringBox: Decodable {
    let s: String?
}

private struct IntBox: Decodable {
    let age: Int
}

private struct UIntBox: Decodable {
    let n: UInt
}

private struct DoubleBox: Decodable {
    let x: Double
}

private struct FlagAndName: Decodable {
    let flag: String?
    let name: String
}

/// Requests a nested unkeyed container from a keyed container; used to probe
/// the error thrown when the node is not an array.
private struct NestedUnkeyedProbe: Decodable {
    enum CodingKeys: String, CodingKey { case items }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        _ = try container.nestedUnkeyedContainer(forKey: .items)
    }
}

/// Requests a nested unkeyed container from within an unkeyed container; used
/// to probe the error thrown when the element is not an array.
private struct NestedUnkeyedInArrayProbe: Decodable {
    enum CodingKeys: String, CodingKey { case items }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unkeyed = try container.nestedUnkeyedContainer(forKey: .items)
        _ = try unkeyed.nestedUnkeyedContainer()
    }
}

private struct IntItems: Decodable {
    let items: [Int]
}

private struct Tag: Decodable {
    let name: String
}

private struct TagItems: Decodable {
    let items: [Tag]
}

private struct Address: Codable, Equatable {
    let city: String
}

private struct HasAddress: Decodable {
    let address: Address
}

private struct Name: Codable, Equatable {
    let firstName: String
    let lastName: String
}

private struct DateBox: Codable {
    let d: Date
}

private struct DataBox: Codable {
    let d: Data
}

private struct Person: Codable, Equatable {
    let name: String
    let age: Int
    let weight: Double
    let admin: Bool
    let nickname: String?
    let tags: [String]
    let address: Address
}
