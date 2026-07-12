import XCTest
@testable import Papyrus

/// Upstream #62 (i): non-Part fields in `@Multipart` requests are converted
/// to `Part`s at add time when the builder's encoder is a
/// `MultipartEncoder`.
final class MixedMultipartTests: XCTestCase {

    private func multipartBuilder(boundary: String = "b") -> RequestBuilder {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "chat")
        req.requestBodyEncoder = MultipartEncoder(boundary: boundary)
        return req
    }

    func testMixedPartAndStringFieldsFrameCorrectly() throws {
        // The upstream reproduction: a Part and a String side by side. The
        // String becomes a text part — Content-Disposition only, no
        // Content-Type (standard for form-data text fields).
        var req = multipartBuilder()
        try req.addField("image", value: Part(data: Data("PNG".utf8), fileName: "i.png", mimeType: "image/png"))
        try req.addField("msg", value: "hello")
        let (body, _) = try req.bodyAndHeaders()

        XCTAssertEqual(body?.utf8String, """
            --b\r
            Content-Disposition: form-data; name="image"; filename="i.png"\r
            Content-Type: image/png\r
            \r
            PNG\r
            --b\r
            Content-Disposition: form-data; name="msg"\r
            \r
            hello\r
            --b--\r

            """
        )
    }

    func testNonPartFieldFirstThenPartAlsoWorks() throws {
        // Pre-#62 this order threw at add time ("already had non multipart
        // fields"); with the encoder-based context both orders join the
        // same multipart body.
        var req = multipartBuilder()
        try req.addField("msg", value: "hello")
        try req.addField("image", value: Part(data: Data("PNG".utf8)))
        let (body, _) = try req.bodyAndHeaders()

        XCTAssertEqual(body?.utf8String, """
            --b\r
            Content-Disposition: form-data; name="image"\r
            \r
            PNG\r
            --b\r
            Content-Disposition: form-data; name="msg"\r
            \r
            hello\r
            --b--\r

            """
        )
    }

    func testScalarFieldsBecomeTextParts() throws {
        var req = multipartBuilder()
        try req.addField("count", value: 42)
        try req.addField("flag", value: true)
        try req.addField("ratio", value: 1.5)
        let (body, _) = try req.bodyAndHeaders()

        XCTAssertEqual(body?.utf8String, """
            --b\r
            Content-Disposition: form-data; name="count"\r
            \r
            42\r
            --b\r
            Content-Disposition: form-data; name="flag"\r
            \r
            true\r
            --b\r
            Content-Disposition: form-data; name="ratio"\r
            \r
            1.5\r
            --b--\r

            """
        )
    }

    func testDataFieldBecomesOctetStreamPart() throws {
        var req = multipartBuilder()
        try req.addField("blob", value: Data([0x68, 0x69]))
        let (body, _) = try req.bodyAndHeaders()

        XCTAssertEqual(body?.utf8String, """
            --b\r
            Content-Disposition: form-data; name="blob"\r
            Content-Type: application/octet-stream\r
            \r
            hi\r
            --b--\r

            """
        )
    }

    func testEncodableFieldBecomesJSONPart() throws {
        struct Payload: Codable {
            let x: Int
        }

        var req = multipartBuilder()
        try req.addField("meta", value: Payload(x: 7))
        let (body, _) = try req.bodyAndHeaders()

        XCTAssertEqual(body?.utf8String, """
            --b\r
            Content-Disposition: form-data; name="meta"\r
            Content-Type: application/json\r
            \r
            {"x":7}\r
            --b--\r

            """
        )
    }

    func testQuoteInConvertedFieldNameStaysEscaped() throws {
        // RT-M6 interplay: framing-hostile characters in the NAME of a
        // converted field keep the RFC 7578 escaping.
        var req = multipartBuilder()
        try req.addField("evil\"name", value: "x", mapKey: false)
        let (body, _) = try req.bodyAndHeaders()

        XCTAssertEqual(body?.utf8String, """
            --b\r
            Content-Disposition: form-data; name="evil%22name"\r
            \r
            x\r
            --b--\r

            """
        )
    }

    func testKeyMappingAppliesToConvertedFields() throws {
        var req = multipartBuilder()
        req.keyMapping = .snakeCase
        try req.addField("userName", value: "k")
        let (body, _) = try req.bodyAndHeaders()

        XCTAssertEqual(body?.utf8String, """
            --b\r
            Content-Disposition: form-data; name="user_name"\r
            \r
            k\r
            --b--\r

            """
        )
    }

    func testMutualExclusionStillThrowsWithoutMultipartEncoder() throws {
        // The conversion is gated on the CONFIGURED encoder (generated code
        // sets @Multipart's encoder before any field statements; manual
        // builders must do the same). Under a JSON encoder the historic
        // mutual-exclusion throws are unchanged.
        var partFirst = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "x")
        try partFirst.addField("image", value: Part(data: Data()))
        XCTAssertThrowsError(try partFirst.addField("msg", value: "hello")) { error in
            guard let error = error as? PapyrusError else {
                return XCTFail("Expected PapyrusError, got \(error)")
            }

            XCTAssertTrue(error.message.contains("mutually exclusive"))
        }

        var fieldFirst = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "x")
        try fieldFirst.addField("msg", value: "hello")
        XCTAssertThrowsError(try fieldFirst.addField("image", value: Part(data: Data()))) { error in
            guard let error = error as? PapyrusError else {
                return XCTFail("Expected PapyrusError, got \(error)")
            }

            XCTAssertTrue(error.message.contains("non multipart fields"))
        }
    }
}

extension Data {
    fileprivate var utf8String: String {
        String(decoding: self, as: UTF8.self)
    }
}
