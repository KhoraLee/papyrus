import XCTest
@testable import Papyrus

/// Characterization tests pinning the CURRENT behavior of
/// `URLEncodedFormEncoder` ahead of upcoming refactors. These tests document
/// behavior as-is (including quirks flagged by audit findings m8/m9); they are
/// not an endorsement of that behavior.
///
/// Note: `URLEncodedFormEncoder` has two `encode` overloads (its own
/// `-> String` and the `HTTPBodyEncoder` conformance `-> Data`), so all call
/// sites below are explicitly typed as `String`.
final class URLEncodedFormEncoderTests: XCTestCase {

    // MARK: Helpers

    /// Map iteration order is not deterministic, so multi-field outputs are
    /// compared as sorted `key=value` pairs.
    private func sortedPairs(_ encoded: String) -> [String] {
        encoded.split(separator: "&").map(String.init).sorted()
    }

    // MARK: Flat structs

    func testFlatStructScalars() throws {
        let encoder = URLEncodedFormEncoder()
        let value = FlatScalars(name: "Alice", age: 30, weight: 61.5, admin: true)
        let encoded: String = try encoder.encode(value)
        XCTAssertEqual(sortedPairs(encoded), ["admin=true", "age=30", "name=Alice", "weight=61.5"])
    }

    func testBoolEncodesAsTrueFalseLiterals() throws {
        // Bools encode as "true"/"false", not "1"/"0".
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(TwoFlags(yes: true, no: false))
        XCTAssertEqual(sortedPairs(encoded), ["no=false", "yes=true"])
    }

    func testEmptyStructEncodesToEmptyString() throws {
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(Empty())
        XCTAssertEqual(encoded, "")
    }

    // MARK: Optionals

    func testNilOptionalsAreOmitted() throws {
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(OptionalFields(name: nil, age: nil))
        XCTAssertEqual(encoded, "")
    }

    func testPresentOptionalsAreEncoded() throws {
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(OptionalFields(name: "x", age: nil))
        XCTAssertEqual(encoded, "name=x")
    }

    // MARK: Arrays

    func testArrayUsesPercentEncodedBracketNotation() throws {
        // NOTE: current behavior — repeated `key[]=` pairs with the brackets
        // percent-encoded as %5B%5D (recent fix: keys and brackets are
        // percent-encoded).
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(IntItems(items: [1, 2, 3]))
        XCTAssertEqual(encoded, "items%5B%5D=1&items%5B%5D=2&items%5B%5D=3")
    }

    func testArrayValuesArePercentEncoded() throws {
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(StringItems(tags: ["a b", "c&d"]))
        XCTAssertEqual(encoded, "tags%5B%5D=a%20b&tags%5B%5D=c%26d")
    }

    func testEmptyArrayIsOmittedEntirely() throws {
        // NOTE: current behavior, possibly buggy — an empty array leaves no
        // trace in the output, so a non-optional [T] field cannot round-trip
        // when empty (decode then fails with keyNotFound).
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(IntItems(items: []))
        XCTAssertEqual(encoded, "")
    }

    func testArrayOfStructsEncodesBracketPairNotation() throws {
        // NOTE: current behavior — audit m8: the encoder happily produces
        // `items[][name]=` style output, but URLEncodedFormDecoder does NOT
        // support maps inside arrays, so this shape cannot round-trip.
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(TagItems(items: [Tag(name: "a"), Tag(name: "b")]))
        XCTAssertEqual(encoded, "items%5B%5D%5Bname%5D=a&items%5B%5D%5Bname%5D=b")
    }

    // MARK: Nested structs and dictionaries

    func testNestedStructUsesPercentEncodedBracketKeys() throws {
        // NOTE: current behavior — nested key brackets are percent-encoded
        // (recent fix).
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(HasAddress(address: Address(city: "NYC")))
        XCTAssertEqual(encoded, "address%5Bcity%5D=NYC")
    }

    func testDeeplyNestedStructKeys() throws {
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(Level1(a: Level2(b: Level3(c: 1))))
        XCTAssertEqual(encoded, "a%5Bb%5D%5Bc%5D=1")
    }

    func testStringDictionaryEncoding() throws {
        let encoder = URLEncodedFormEncoder()
        let single: String = try encoder.encode(["key": "value"])
        XCTAssertEqual(single, "key=value")

        let multi: String = try encoder.encode(["a": "1", "b": "2"])
        XCTAssertEqual(sortedPairs(multi), ["a=1", "b=2"])
    }

    func testNestedDictionaryEncoding() throws {
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(["outer": ["inner": "v"]])
        XCTAssertEqual(encoded, "outer%5Binner%5D=v")
    }

    // MARK: Percent-encoding of values and keys

    func testReservedCharactersInValuesArePercentEncoded() throws {
        // Space becomes %20 (not "+"), and &, =, +, /, ?, # are all escaped.
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(Query(q: "a b&c=d+e/f?g#h"))
        XCTAssertEqual(encoded, "q=a%20b%26c%3Dd%2Be%2Ff%3Fg%23h")
    }

    func testUnreservedCharactersAreNotEncoded() throws {
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(Query(q: "AZaz09-_.~"))
        XCTAssertEqual(encoded, "q=AZaz09-_.~")
    }

    func testDictionaryKeysArePercentEncoded() throws {
        // NOTE: current behavior — keys are percent-encoded the same way as
        // values (recent fix).
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(["hello world&": "v"])
        XCTAssertEqual(encoded, "hello%20world%26=v")
    }

    // MARK: KeyMapping

    func testSnakeCaseKeyMapping() throws {
        let encoder = URLEncodedFormEncoder(keyMapping: .snakeCase)
        let encoded: String = try encoder.encode(Name(firstName: "John", lastName: "Doe"))
        XCTAssertEqual(sortedPairs(encoded), ["first_name=John", "last_name=Doe"])
    }

    func testSnakeCaseKeyMappingAppliesToNestedKeys() throws {
        let encoder = URLEncodedFormEncoder(keyMapping: .snakeCase)
        let encoded: String = try encoder.encode(Profile(userInfo: FullName(fullName: "Jo")))
        XCTAssertEqual(encoded, "user_info%5Bfull_name%5D=Jo")
    }

    func testSnakeCaseKeyMappingDoesNotMapDictionaryKeys() throws {
        // NOTE: current behavior — dictionary keys are deliberately exempt
        // from KeyMapping on encode (mirroring JSONEncoder), but the decoder
        // DOES apply KeyMapping to every incoming key, so dictionaries cannot
        // round-trip under .snakeCase. See the matching decoder test.
        let encoder = URLEncodedFormEncoder(keyMapping: .snakeCase)
        let encoded: String = try encoder.encode(["fooBar": "x"])
        XCTAssertEqual(encoded, "fooBar=x")
    }

    // MARK: Date strategies

    func testDateDeferredToDate() throws {
        // Default strategy encodes timeIntervalSinceReferenceDate as Double.
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(DateBox(d: Date(timeIntervalSinceReferenceDate: 1000)))
        XCTAssertEqual(encoded, "d=1000.0")
    }

    func testDateSecondsSince1970() throws {
        // NOTE: current behavior — audit m9: timestamps are stringified via
        // Double.description, so they always carry a ".0" suffix.
        let encoder = URLEncodedFormEncoder(dateEncodingStrategy: .secondsSince1970)
        let encoded: String = try encoder.encode(DateBox(d: Date(timeIntervalSince1970: 1000)))
        XCTAssertEqual(encoded, "d=1000.0")
    }

    func testDateMillisecondsSince1970() throws {
        // m9 (fixed 2026-07-12): integral millisecond timestamps no longer
        // carry Double's ".0" suffix; sub-millisecond precision is kept.
        let encoder = URLEncodedFormEncoder(dateEncodingStrategy: .millisecondsSince1970)
        let encoded: String = try encoder.encode(DateBox(d: Date(timeIntervalSince1970: 1)))
        XCTAssertEqual(encoded, "d=1000")

        // 0.0625s is an exact binary fraction, so the Date round-trip is
        // lossless and the sub-millisecond value is preserved verbatim.
        let fractional: String = try encoder.encode(DateBox(d: Date(timeIntervalSince1970: 0.0625)))
        XCTAssertEqual(fractional, "d=62.5")
    }

    func testDateISO8601() throws {
        // The colons of the ISO-8601 string are percent-encoded.
        let encoder = URLEncodedFormEncoder(dateEncodingStrategy: .iso8601)
        let encoded: String = try encoder.encode(DateBox(d: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(encoded, "d=1970-01-01T00%3A00%3A00Z")
    }

    func testDateISO8601ConcurrentEncoding() async throws {
        // The shared iso8601 formatter is used from many tasks at once; every
        // encode must still produce the correct string (the formatter is
        // serialized behind a lock internally).
        let results = await withTaskGroup(of: String?.self) { group in
            for i in 0..<100 {
                group.addTask {
                    let encoder = URLEncodedFormEncoder(dateEncodingStrategy: .iso8601)
                    return try? encoder.encode(DateBox(d: Date(timeIntervalSince1970: TimeInterval(i))))
                }
            }
            var collected: [String?] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        XCTAssertEqual(results.count, 100)
        for result in results {
            let encoded = try XCTUnwrap(result)
            XCTAssertTrue(encoded.hasPrefix("d=1970-01-01T00%3A"), "Unexpected encoding: \(encoded)")
        }
    }

    func testDateFormatted() throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let encoder = URLEncodedFormEncoder(dateEncodingStrategy: .formatted(formatter))
        let encoded: String = try encoder.encode(DateBox(d: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(encoded, "d=1970-01-01")
    }

    func testDateCustomStrategyEncodingAValue() throws {
        // A .custom closure that encodes a value works.
        let encoder = URLEncodedFormEncoder(dateEncodingStrategy: .custom { _, encoder in
            var container = encoder.singleValueContainer()
            try container.encode("custom-date")
        })
        let encoded: String = try encoder.encode(DateBox(d: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(encoded, "d=custom-date")
    }

    func testDateCustomStrategyEncodingNothingThrows() {
        // m9 (fixed 2026-07-12): a .custom closure that encodes nothing used
        // to crash the encoder (popContainer on empty storage); it now throws.
        let encoder = URLEncodedFormEncoder(dateEncodingStrategy: .custom { _, _ in })
        XCTAssertThrowsError(try encoder.encode(DateBox(d: Date())) as String) { error in
            guard case EncodingError.invalidValue(_, let context) = error else {
                return XCTFail("Expected EncodingError.invalidValue, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "The custom dateEncodingStrategy closure didn't encode a value.")
        }
    }

    // MARK: Data

    func testDataEncodesAsBase64() throws {
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(DataBox(d: Data([1, 2, 3])))
        XCTAssertEqual(encoded, "d=AQID")
    }

    func testDataBase64ReservedCharactersArePercentEncoded() throws {
        // Base64 "+" and "=" padding are percent-encoded in the output.
        let encoder = URLEncodedFormEncoder()
        let encoded: String = try encoder.encode(DataBox(d: Data([0xFB, 0xEF])))
        XCTAssertEqual(encoded, "d=%2B%2B8%3D")
    }

    // MARK: Top-level behaviors

    func testTopLevelScalarThrowsInvalidValue() throws {
        // m9 (fixed 2026-07-12): the top-level error message no longer
        // claims "arrays" for scalars — it names the actual requirement.
        let encoder = URLEncodedFormEncoder()
        XCTAssertThrowsError(try encoder.encode("hello") as String) { error in
            guard case EncodingError.invalidValue(_, let context) = error else {
                return XCTFail("Expected EncodingError.invalidValue, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "URLEncodedFormEncoder requires a keyed top-level value (a struct or a dictionary); top-level scalars and arrays cannot be represented in application/x-www-form-urlencoded")
        }
    }

    func testTopLevelArrayThrowsInvalidValue() throws {
        let encoder = URLEncodedFormEncoder()
        XCTAssertThrowsError(try encoder.encode([1, 2, 3]) as String) { error in
            guard case EncodingError.invalidValue(_, let context) = error else {
                return XCTFail("Expected EncodingError.invalidValue, got \(error)")
            }
            XCTAssertEqual(context.debugDescription, "URLEncodedFormEncoder requires a keyed top-level value (a struct or a dictionary); top-level scalars and arrays cannot be represented in application/x-www-form-urlencoded")
        }
    }
}

// MARK: - Fixtures

private struct FlatScalars: Encodable {
    let name: String
    let age: Int
    let weight: Double
    let admin: Bool
}

private struct TwoFlags: Encodable {
    let yes: Bool
    let no: Bool
}

private struct Empty: Encodable {}

private struct OptionalFields: Encodable {
    let name: String?
    let age: Int?
}

private struct IntItems: Encodable {
    let items: [Int]
}

private struct StringItems: Encodable {
    let tags: [String]
}

private struct Tag: Encodable {
    let name: String
}

private struct TagItems: Encodable {
    let items: [Tag]
}

private struct Address: Encodable {
    let city: String
}

private struct HasAddress: Encodable {
    let address: Address
}

private struct Level3: Encodable { let c: Int }
private struct Level2: Encodable { let b: Level3 }
private struct Level1: Encodable { let a: Level2 }

private struct Query: Encodable {
    let q: String
}

private struct Name: Encodable {
    let firstName: String
    let lastName: String
}

private struct FullName: Encodable {
    let fullName: String
}

private struct Profile: Encodable {
    let userInfo: FullName
}

private struct DateBox: Encodable {
    let d: Date
}

private struct DataBox: Encodable {
    let d: Data
}
