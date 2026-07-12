import HTTPTypes
import XCTest
@testable import Papyrus

/// F-04 runtime semantics for QueryMap/FieldMap/HeaderMap — the generated
/// code is a loop over the existing addQuery/addField/addHeaders, so these
/// tests drive the builder the way the generated statements do.
final class ParamMapTests: XCTestCase {

    // MARK: - QueryMap

    func testQueryMapKeysSentVerbatimAndValuesEncoded() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "search")
        req.keyMapping = .snakeCase
        for (key, value) in ["sortOrder": "a b", "lang": "ko"] {
            req.addQuery(key, value: value, mapKey: false)
        }

        let url = try req.fullURL().absoluteString
        let queryPart = String(url.dropFirst("https://example.com/search?".count))
        // Keys stay verbatim (no snake_case despite the KeyMapping); values
        // percent-encode as usual. Dictionary order isn't deterministic —
        // compare sorted.
        XCTAssertEqual(queryPart.split(separator: "&").sorted(), ["lang=ko", "sortOrder=a%20b"])
    }

    func testQueryMapKeyPercentEncoding() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "search")
        for (key, value) in ["a b": "1"] {
            req.addQuery(key, value: value, mapKey: false)
        }

        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/search?a%20b=1")
    }

    func testQueryMapEmptyDictionaryAddsNothing() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "search")
        for (key, value) in [String: String]() {
            req.addQuery(key, value: value, mapKey: false)
        }

        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/search")
    }

    func testQueryMapNilValuesSkipTheirKeys() throws {
        // QueryMap<String?>: the loop's element type is String? and
        // addQuery's nil-skip applies (07-08 실증: E infers as String).
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "search")
        let filters: [String: String?] = ["keep": "1", "drop": nil]
        for (key, value) in filters {
            req.addQuery(key, value: value, mapKey: false)
        }

        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/search?keep=1")
    }

    func testQueryMapCollisionWithImplicitQueryThrows() throws {
        // A3 semantics: the implicit single Query and the explicit map key
        // coexist as distinct ContentKeys and collide at fullURL time when
        // both map to the same final string.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "search")
        req.addQuery("q", value: "implicit")
        for (key, value) in ["q": "explicit"] {
            req.addQuery(key, value: value, mapKey: false)
        }

        XCTAssertThrowsError(try req.fullURL()) { error in
            guard let error = error as? PapyrusError else {
                return XCTFail("Expected PapyrusError, got \(error)")
            }

            XCTAssertTrue(error.message.contains("Multiple keys map to the same value"))
        }
    }

    // MARK: - FieldMap

    func testFieldMapKeysVerbatimInJSONBody() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "submit")
        req.keyMapping = .snakeCase
        for (key, value) in ["userName": "k"] {
            try req.addField(key, value: value, mapKey: false)
        }

        let (body, _) = try req.bodyAndHeaders()
        XCTAssertEqual(body.map { String(decoding: $0, as: UTF8.self) }, #"{"userName":"k"}"#)
    }

    func testFieldMapUnderMultipartBecomesTextParts() throws {
        // F-10 (#62) interplay: non-Part map values follow the mixed-field
        // conversion rules.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "submit")
        req.requestBodyEncoder = MultipartEncoder(boundary: "b")
        for (key, value) in ["msg": "hello"] {
            try req.addField(key, value: value, mapKey: false)
        }

        let (body, _) = try req.bodyAndHeaders()
        XCTAssertEqual(body.map { String(decoding: $0, as: UTF8.self) }, """
            --b\r
            Content-Disposition: form-data; name="msg"\r
            \r
            hello\r
            --b--\r

            """
        )
    }

    func testNilFieldValueSkipsBeforeMultipartExclusivityCheck() throws {
        // Pinned per the 07-08 실증 note: addField's nil-skip guard sits
        // before the Body/Multipart exclusivity checks, so a nil-valued
        // field never throws even in a multipart-body state.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "x")
        try req.addField("image", value: Part(data: Data()))
        let missing: String? = nil
        XCTAssertNoThrow(try req.addField("msg", value: missing))
    }

    // MARK: - HeaderMap

    func testHeaderMapSendsNamesVerbatim() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "proxy")
        try req.addHeaders(["x-trace-id": "1", "xCustom": "2"])
        // addHeaders skips Http-Header-Case conversion; keys land sorted.
        XCTAssertEqual(req.headers.map(\.name.rawName), ["x-trace-id", "xCustom"])
        XCTAssertEqual(req.headers.map(\.value), ["1", "2"])
    }

    func testHeaderMapContentTypeWinsOverEncoder() throws {
        // RT-M3 interplay: a user Content-Type from the map suppresses the
        // encoder-derived one.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "x")
        try req.addHeaders(["content-type": "application/vnd.custom+json"])
        try req.addField("a", value: "1")

        let (_, headers) = try req.bodyAndHeaders()
        // Exactly one field, the user's spelling preserved.
        XCTAssertEqual(headers[.contentType], "application/vnd.custom+json")
        XCTAssertEqual(headers[values: .contentType].count, 1)
        XCTAssertEqual(headers[fields: .contentType].first?.name.rawName, "content-type")
    }
}
