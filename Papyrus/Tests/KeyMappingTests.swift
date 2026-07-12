import XCTest
@testable import Papyrus

final class KeyMappingTests: XCTestCase {
    private let pairs = [
        "fooBar": "foo_bar",
        "foo1": "foo1",
        "fooBarBaz": "foo_bar_baz",
        "_bar_": "_bar_"
    ]

    func testCustom() {
        let custom = KeyMapping.custom(to: { $0 + "_" }, from: { "_" + $0 })
        for (one, two) in pairs {
            XCTAssertEqual(custom.encode(one), one + "_")
            XCTAssertEqual(custom.encode(two), two + "_")
            XCTAssertEqual(custom.decode(one), "_" + one)
            XCTAssertEqual(custom.decode(two), "_" + two)
        }
    }

    func testSnakeCase() {
        let snake = KeyMapping.snakeCase
        for (one, two) in pairs {
            XCTAssertEqual(snake.encode(one), two)
            XCTAssertEqual(snake.decode(two), one)
        }

        XCTAssertEqual(snake.encode("testJSON"), "test_json")
    }

    func testDefault() {
        let `default` = KeyMapping.useDefaultKeys
        for (one, two) in pairs {
            XCTAssertEqual(`default`.encode(one), one)
            XCTAssertEqual(`default`.encode(two), two)
            XCTAssertEqual(`default`.decode(one), one)
            XCTAssertEqual(`default`.decode(two), two)
        }
    }
    // MARK: m6 — with(keyMapping:) subclass safety & builder-level caching

    func testSubclassedJSONEncoderWithKeyMappingDoesNotTrap() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "POST", path: "/baz")
        req.requestBodyEncoder = TracingJSONEncoder()
        req.keyMapping = .snakeCase

        // No trap; subclass identity is preserved and the mapping is applied
        // in place (documented fallback for non-recreatable subclasses).
        XCTAssertTrue(req.requestBodyEncoder is TracingJSONEncoder)

        try req.addField("someGreatString", value: "x")
        let (body, _) = try req.bodyAndHeaders()
        let json = String(decoding: try XCTUnwrap(body), as: UTF8.self)
        XCTAssertTrue(json.contains("some_great_string"), json)
    }

    func testSubclassedJSONDecoderWithKeyMappingDoesNotTrap() throws {
        struct Person: Decodable, Equatable { let someGreatString: String }

        let mapped = TracingJSONDecoder().with(keyMapping: .snakeCase)
        XCTAssertTrue(mapped is TracingJSONDecoder)

        let data = Data(#"{"some_great_string":"x"}"#.utf8)
        XCTAssertEqual(try mapped.decode(Person.self, from: data), Person(someGreatString: "x"))
    }

    func testKeyMappedCodersAreCachedNotRebuiltPerAccess() {
        var req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        req.keyMapping = .snakeCase

        // Reference-typed coders must come back as the same instance across
        // accesses — mapping happens when inputs change, not per access.
        let decoderA = req.responseBodyDecoder as AnyObject
        let decoderB = req.responseBodyDecoder as AnyObject
        XCTAssertTrue(decoderA === decoderB)

        let encoderA = req.requestBodyEncoder as AnyObject
        let encoderB = req.requestBodyEncoder as AnyObject
        XCTAssertTrue(encoderA === encoderB)
    }

    func testSubclassedCoderKeyMappingIsNotRevertedByNil() throws {
        // m6 pinned limitation: subclass coders get the mapping applied IN
        // PLACE (they can't be recreated — no required init), so setting
        // keyMapping back to nil cannot restore the original strategy. Plain
        // JSONEncoder/JSONDecoder instances DO revert (fresh copies are
        // derived from the raw stored coder). Toggle KeyMapping off with a
        // subclass coder and you keep the last mapping — documented.
        struct P: Decodable, Equatable { let someGreatString: String }
        var req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        req.responseBodyDecoder = TracingJSONDecoder()
        req.keyMapping = .snakeCase
        req.keyMapping = nil

        let snake = Data(#"{"some_great_string":"x"}"#.utf8)
        XCTAssertEqual(try req.responseBodyDecoder.decode(P.self, from: snake),
                       P(someGreatString: "x"),
                       "subclass keeps the in-place mapping after keyMapping is cleared")
    }

    func testSubclassCoderAliasingAcrossBuilderCopies() throws {
        // Verification round (m6 pinned limitation): subclass coders are
        // mutated in place, so RequestBuilder copies that share the instance
        // observe each other's KeyMapping — documented on with(keyMapping:).
        struct P: Decodable, Equatable { let someGreatString: String }
        var a = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        a.responseBodyDecoder = TracingJSONDecoder()
        var b = a
        b.keyMapping = .snakeCase

        let snake = Data(#"{"some_great_string":"x"}"#.utf8)
        XCTAssertEqual(try a.responseBodyDecoder.decode(P.self, from: snake),
                       P(someGreatString: "x"),
                       "copy `b`'s mapping is visible through `a` — shared subclass instance")
    }

    func testChangingKeyMappingRemapsCachedCoders() throws {
        struct Person: Decodable, Equatable { let someGreatString: String }
        var req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")

        req.keyMapping = .snakeCase
        let snake = Data(#"{"some_great_string":"x"}"#.utf8)
        XCTAssertEqual(try req.responseBodyDecoder.decode(Person.self, from: snake),
                       Person(someGreatString: "x"))

        req.keyMapping = nil
        let camel = Data(#"{"someGreatString":"x"}"#.utf8)
        XCTAssertEqual(try req.responseBodyDecoder.decode(Person.self, from: camel),
                       Person(someGreatString: "x"))
    }
}

private final class TracingJSONEncoder: JSONEncoder, @unchecked Sendable {}
private final class TracingJSONDecoder: JSONDecoder, @unchecked Sendable {}
