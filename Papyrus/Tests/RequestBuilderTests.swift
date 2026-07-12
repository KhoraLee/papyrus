import HTTPTypes
import XCTest
@testable import Papyrus

final class RequestBuilderTests: XCTestCase {
    func testPath() throws {
        let req = RequestBuilder(baseURL: "foo/", method: "bar", path: "baz")
        XCTAssertEqual(try req.fullURL().absoluteString, "foo/baz")
    }

    func testPathNoTrailingSlash() throws {
        let req = RequestBuilder(baseURL: "foo", method: "bar", path: "/baz")
        XCTAssertEqual(try req.fullURL().absoluteString, "foo/baz")
    }

    func testPathDoubleSlash() throws {
        let req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        XCTAssertEqual(try req.fullURL().absoluteString, "foo/baz")
    }

    func testHeaderCaseConversion() throws {
        var req = RequestBuilder(baseURL: "foo", method: "GET", path: "/baz")
        try req.addHeader("contentType", value: "a")
        try req.addHeader("X-Custom", value: "b")
        try req.addHeader("Authorization", value: "c")
        XCTAssertEqual(req.headers, [
            .contentType: "a",
            HTTPField.Name("X-Custom")!: "b",
            .authorization: "c",
        ])
    }

    func testAddHeaderInvalidNameThrows() throws {
        // `HTTPField.Name` rejects non-token names (RFC 9110); the builder
        // surfaces that as a PapyrusError instead of trapping (A7).
        var req = RequestBuilder(baseURL: "foo", method: "GET", path: "/baz")
        XCTAssertThrowsError(try req.addHeader("X Bad Name", value: "v", convertToHeaderCase: false)) { error in
            guard let error = error as? PapyrusError else {
                XCTFail("Expected a PapyrusError, got \(error).")
                return
            }

            XCTAssertTrue(error.message.contains("X Bad Name"))
        }
        // Dictionary form throws too, deterministically (keys are visited
        // sorted, and `Also:Bad` sorts before `Fine`, so nothing lands).
        XCTAssertThrowsError(try req.addHeaders(["Fine": "v", "Also:Bad": "v"]))
        XCTAssertTrue(req.headers.isEmpty)
    }

    func testMultipart() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = MultipartEncoder(boundary: UUID().uuidString)
        req.requestBodyEncoder = encoder
        try req.addField("a", value: Part(data: Data("one".utf8), fileName: "one.txt", mimeType: "text/plain"))
        try req.addField("b", value: Part(data: Data("two".utf8)))
        let (body, headers) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        // 0. Assert Headers

        XCTAssertEqual(headers, [
            .contentType: "multipart/form-data; boundary=\(encoder.boundary)",
            .contentLength: "266"
        ])

        // 1. Assert Body

        XCTAssertEqual(body.string, """
            --\(encoder.boundary)\r
            Content-Disposition: form-data; name="a"; filename="one.txt"\r
            Content-Type: text/plain\r
            \r
            one\r
            --\(encoder.boundary)\r
            Content-Disposition: form-data; name="b"\r
            \r
            two\r
            --\(encoder.boundary)--\r

            """
        )
    }

    func testMultipartEscapesQuotesAndNewlinesInNameAndFileName() throws {
        // A `"` or CR/LF in a part name or filename must not break the
        // Content-Disposition header framing (header injection). Per the
        // RFC 7578 §4.2 recommendation they are percent-encoded.
        let encoder = MultipartEncoder(boundary: "b")
        let parts: [String: Part] = [
            "field": Part(
                data: Data("data".utf8),
                name: "evil\"name\r\nX-Injected: 1",
                fileName: "evil\"file\r\nX-Injected: 2"
            ),
        ]

        let body = try encoder.encode(parts)
        XCTAssertEqual(body.string, """
            --b\r
            Content-Disposition: form-data; name="evil%22name%0D%0AX-Injected: 1"; filename="evil%22file%0D%0AX-Injected: 2"\r
            \r
            data\r
            --b--\r

            """
        )
    }

    func testJSON() async throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        req.requestBodyEncoder = encoder
        try req.addField("a", value: "one")
        try req.addField("b", value: "two")
        let (body, headers) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        // 0. Assert Headers

        XCTAssertEqual(headers, [
            .contentType: "application/json",
            .contentLength: "32"
        ])

        // 1. Assert Body

        XCTAssertEqual(body.string, """
            {
              "a" : "one",
              "b" : "two"
            }
            """
        )
    }

    func testURLForm() async throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        req.requestBodyEncoder = URLEncodedFormEncoder()
        try req.addField("a", value: "one")
        try req.addField("b", value: "two")
        let (body, headers) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        // 0. Assert Headers

        XCTAssertEqual(headers, [
            .contentType: "application/x-www-form-urlencoded",
            .contentLength: "11"
        ])

        // 1. Assert Body
        XCTAssertTrue(["a=one&b=two", "b=two&a=one"].contains(body.string))
    }

    // MARK: - Content Headers

    func testUserContentTypeIsNotOverwrittenByEncoder() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "POST", path: "/baz")
        try req.addHeader("Content-Type", value: "application/vnd.api+json")
        try req.setBody(["a": "one"])
        let (body, headers) = try req.bodyAndHeaders()
        XCTAssertNotNil(body)
        XCTAssertEqual(headers[.contentType], "application/vnd.api+json")
    }

    func testUserContentTypeIsRespectedCaseInsensitively() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "POST", path: "/baz")
        try req.addHeaders(["content-type": "application/vnd.api+json"])
        try req.setBody(["a": "one"])
        let (_, headers) = try req.bodyAndHeaders()
        // The user's field wins under any casing — exactly one field, the
        // user's spelling preserved (`rawName`), no second one added.
        XCTAssertEqual(headers[.contentType], "application/vnd.api+json")
        XCTAssertEqual(headers[values: .contentType].count, 1)
        XCTAssertEqual(headers[fields: .contentType].first?.name.rawName, "content-type")
    }

    func testUserContentLengthIsNotOverwritten() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "POST", path: "/baz")
        try req.addHeader("Content-Length", value: "999")
        try req.setBody(["a": "one"])
        let (body, headers) = try req.bodyAndHeaders()
        XCTAssertNotNil(body)
        XCTAssertEqual(headers[.contentLength], "999")
    }

    func testUserContentLengthIsRespectedCaseInsensitively() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "POST", path: "/baz")
        try req.addHeaders(["content-length": "999"])
        try req.setBody(["a": "one"])
        let (_, headers) = try req.bodyAndHeaders()
        // The user's casing wins; no second field is added.
        XCTAssertEqual(headers[.contentLength], "999")
        XCTAssertEqual(headers[values: .contentLength].count, 1)
        XCTAssertEqual(headers[fields: .contentLength].first?.name.rawName, "content-length")
    }

    func testNoBodyOmitsContentTypeAndContentLength() throws {
        let req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        let (body, headers) = try req.bodyAndHeaders()
        XCTAssertNil(body)
        XCTAssertNil(headers[.contentType])
        XCTAssertNil(headers[.contentLength])
    }

    // MARK: - Percent Encoding Tests

    func testPathParameterPercentEncodesSlash() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "bar/:baz")
        req.addParameter("baz", value: "a/b")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/bar/a%2Fb")
    }

    func testPathParameterPercentEncodesQuestionMarkAndHash() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "bar/:baz")
        req.addParameter("baz", value: "a?b#c")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/bar/a%3Fb%23c")
    }

    func testPathParameterPercentEncodesSpace() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "bar/:baz")
        req.addParameter("baz", value: "a b")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/bar/a%20b")
    }

    func testQueryArrayKeyBracketsArePercentEncoded() throws {
        // Assert the raw encoder output; some platforms leniently auto-encode
        // invalid characters in `URL(string:)`, masking unencoded brackets.
        let queryString: String = try URLEncodedFormEncoder().encode(["a": ["one", "two"]])
        XCTAssertEqual(queryString, "a%5B%5D=one&a%5B%5D=two")

        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addQuery("a", value: ["one", "two"])
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/baz?a%5B%5D=one&a%5B%5D=two")
    }

    func testQueryNestedDictionaryKeyIsPercentEncoded() throws {
        let queryString: String = try URLEncodedFormEncoder().encode(["filter": ["min max": "1&2"]])
        XCTAssertEqual(queryString, "filter%5Bmin%20max%5D=1%262")

        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addQuery("filter", value: ["min max": "1&2"])
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/baz?filter%5Bmin%20max%5D=1%262")
    }

    func testQueryValueWithReservedCharactersIsPercentEncoded() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addQuery("q", value: "a b&c=d")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/baz?q=a%20b%26c%3Dd")
    }

    // MARK: - Encoding Strategy Tests

    func testJSONDateEncodingStrategyISO8601() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        req.requestBodyEncoder = encoder

        let date = Date(timeIntervalSince1970: 0) // 1970-01-01T00:00:00Z
        try req.addField("date", value: date)

        let (body, _) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        XCTAssertEqual(body.string, """
            {"date":"1970-01-01T00:00:00Z"}
            """)
    }

    func testJSONDateEncodingStrategySecondsSince1970() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        req.requestBodyEncoder = encoder

        let date = Date(timeIntervalSince1970: 1000.5)
        try req.addField("date", value: date)

        let (body, _) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        XCTAssertEqual(body.string, """
            {"date":1000.5}
            """)
    }

    func testJSONDateEncodingStrategyMillisecondsSince1970() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        req.requestBodyEncoder = encoder

        let date = Date(timeIntervalSince1970: 10.5)
        try req.addField("date", value: date)

        let (body, _) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        // Platform differences: macOS outputs "10500", Linux Swift 5.9 outputs "10500.0"
        XCTAssertTrue(
            body.string == #"{"date":10500}"# ||
            body.string == #"{"date":10500.0}"#
        )
    }

    func testJSONDateEncodingStrategyFormatted() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        encoder.dateEncodingStrategy = .formatted(formatter)
        req.requestBodyEncoder = encoder

        let date = Date(timeIntervalSince1970: 0)
        try req.addField("date", value: date)

        let (body, _) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        XCTAssertEqual(body.string, """
            {"date":"1970-01-01"}
            """)
    }

    func testJSONDataEncodingStrategyBase64() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .base64
        req.requestBodyEncoder = encoder

        let data = Data("hello".utf8)
        try req.addField("data", value: data)

        let (body, _) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        XCTAssertEqual(body.string, """
            {"data":"aGVsbG8="}
            """)
    }

    func testJSONMultipleFieldsWithDate() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .sortedKeys
        req.requestBodyEncoder = encoder

        try req.addField("name", value: "test")
        try req.addField("createdAt", value: Date(timeIntervalSince1970: 1000))
        try req.addField("count", value: 42)

        let (body, _) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        // Platform differences: macOS outputs "1000", Linux Swift 5.9 outputs "1000.0"
        XCTAssertTrue(
            body.string == #"{"count":42,"createdAt":1000,"name":"test"}"# ||
            body.string == #"{"count":42,"createdAt":1000.0,"name":"test"}"#
        )
    }

    func testQueryDateEncodingStrategy() throws {
        var req = RequestBuilder(baseURL: "https://api.example.com/", method: "GET", path: "search")
        var queryEncoder = req.queryEncoder
        queryEncoder.dateEncodingStrategy = .secondsSince1970
        req.queryEncoder = queryEncoder

        let date = Date(timeIntervalSince1970: 1000)
        req.addQuery("since", value: date)

        let url = try req.fullURL()
        XCTAssertEqual(url.absoluteString, "https://api.example.com/search?since=1000.0")
    }

    // MARK: - Key Mapping Collision Tests

    func testFieldsKeyMappingCollisionThrows() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        req.keyMapping = .snakeCase
        try req.addField("userId", value: "one")
        try req.addField("user_id", value: "two")
        XCTAssertThrowsError(try req.bodyAndHeaders()) { error in
            guard let error = error as? PapyrusError else {
                XCTFail("Expected a PapyrusError, got \(error).")
                return
            }

            XCTAssertTrue(error.message.contains("user_id"))
        }
    }

    func testFieldsExplicitKeyCollisionThrows() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        req.keyMapping = .snakeCase
        try req.addField("userId", value: "one")
        try req.addField("user_id", value: "two", mapKey: false)
        XCTAssertThrowsError(try req.bodyAndHeaders()) { error in
            guard let error = error as? PapyrusError else {
                XCTFail("Expected a PapyrusError, got \(error).")
                return
            }

            XCTAssertTrue(error.message.contains("user_id"))
        }
    }

    func testMultipartKeyMappingCollisionThrows() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        req.keyMapping = .snakeCase
        req.requestBodyEncoder = MultipartEncoder(boundary: UUID().uuidString)
        try req.addField("userId", value: Part(data: Data("one".utf8)))
        try req.addField("user_id", value: Part(data: Data("two".utf8)))
        XCTAssertThrowsError(try req.bodyAndHeaders()) { error in
            guard let error = error as? PapyrusError else {
                XCTFail("Expected a PapyrusError, got \(error).")
                return
            }

            XCTAssertTrue(error.message.contains("user_id"))
        }
    }

    func testQueryKeyMappingCollisionThrows() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        req.keyMapping = .snakeCase
        req.addQuery("userId", value: "one")
        req.addQuery("user_id", value: "two")
        XCTAssertThrowsError(try req.fullURL()) { error in
            guard let error = error as? PapyrusError else {
                XCTFail("Expected a PapyrusError, got \(error).")
                return
            }

            XCTAssertTrue(error.message.contains("user_id"))
        }
    }

    func testJSONNonConformingFloatEncodingStrategy() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity",
            negativeInfinity: "-Infinity",
            nan: "NaN"
        )
        req.requestBodyEncoder = encoder

        try req.addField("value", value: Double.nan)

        let (body, _) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        XCTAssertEqual(body.string, """
            {"value":"NaN"}
            """)
    }

    // MARK: - Nil Fields

    func testNilFieldIsOmittedFromJSON() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        req.requestBodyEncoder = encoder

        let missing: String? = nil
        try req.addField("present", value: "here")
        try req.addField("missing", value: missing)

        let (body, _) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        XCTAssertEqual(body.string, #"{"present":"here"}"#)
    }

    func testNilFieldIsOmittedFromURLForm() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        req.requestBodyEncoder = URLEncodedFormEncoder()

        let missing: Int? = nil
        try req.addField("present", value: "here")
        try req.addField("missing", value: missing)

        let (body, _) = try req.bodyAndHeaders()
        guard let body else {
            XCTFail()
            return
        }

        XCTAssertEqual(body.string, "present=here")
    }

    // MARK: - Throwing Instead of Crashing

    func testSetBodyTwiceThrows() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        try req.setBody("first")
        XCTAssertThrowsError(try req.setBody("second")) { error in
            XCTAssertTrue(error is PapyrusError)
        }
    }

    func testAddPartAfterBodyThrows() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        try req.setBody("body")
        XCTAssertThrowsError(try req.addField("a", value: Part(data: Data("one".utf8)))) { error in
            XCTAssertTrue(error is PapyrusError)
        }
    }

    func testAddPartAfterFieldThrows() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        try req.addField("a", value: "one")
        XCTAssertThrowsError(try req.addField("b", value: Part(data: Data("two".utf8)))) { error in
            XCTAssertTrue(error is PapyrusError)
        }
    }

    func testAddFieldAfterPartThrows() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        try req.addField("a", value: Part(data: Data("one".utf8)))
        XCTAssertThrowsError(try req.addField("b", value: "two")) { error in
            XCTAssertTrue(error is PapyrusError)
        }
    }

    func testAddFieldAfterBodyThrows() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        try req.setBody("body")
        XCTAssertThrowsError(try req.addField("a", value: "one")) { error in
            XCTAssertTrue(error is PapyrusError)
        }
    }

    func testMultipartEncoderRejectsNonKeyedTopLevel() {
        // #62 (ii): arbitrary Encodable bodies are supported via their
        // top-level keyed fields — a bare scalar has none, so it is
        // rejected with a message naming the requirement (the exact shapes
        // are pinned in MixedMultipartTests).
        let encoder = MultipartEncoder()
        XCTAssertThrowsError(try encoder.encode("not multipart")) { error in
            XCTAssertTrue(error is PapyrusError)
        }
    }

    func testMultipartDecoderThrows() {
        let decoder = MultipartDecoder()
        XCTAssertThrowsError(try decoder.decode(String.self, from: Data())) { error in
            XCTAssertTrue(error is PapyrusError)
        }
    }

    func testURLFormKeyedSuperDecoderThrows() {
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode(KeyedSuperDecoderProbe.self, from: "a=1"))
        XCTAssertThrowsError(try decoder.decode(KeyedSuperDecoderForKeyProbe.self, from: "a=1"))
    }

    func testURLFormUnkeyedSuperDecoderThrows() {
        let decoder = URLEncodedFormDecoder()
        XCTAssertThrowsError(try decoder.decode(UnkeyedSuperDecoderProbe.self, from: "a[]=1"))
    }
}

private enum ProbeKey: String, CodingKey {
    case a
}

private struct KeyedSuperDecoderProbe: Decodable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: ProbeKey.self)
        _ = try container.superDecoder()
    }
}

private struct KeyedSuperDecoderForKeyProbe: Decodable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: ProbeKey.self)
        _ = try container.superDecoder(forKey: .a)
    }
}

private struct UnkeyedSuperDecoderProbe: Decodable {
    init(from decoder: any Decoder) throws {
        let keyed = try decoder.container(keyedBy: ProbeKey.self)
        var unkeyed = try keyed.nestedUnkeyedContainer(forKey: .a)
        _ = try unkeyed.superDecoder()
    }
}

extension Data {
    fileprivate var string: String {
        String(decoding: self, as: UTF8.self)
    }
}
