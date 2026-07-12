import HTTPTypes
import XCTest
@testable import Papyrus

final class ResponseTests: XCTestCase {
    func testValidate() {
        enum TestError: Error {
            case test
        }

        let res: any PapyrusResponse = .error(TestError.test)
        XCTAssertThrowsError(try res.validate())
    }

    func testCustomResponseURLAccessorsReturnNil() {
        let res: any PapyrusResponse = CustomResponse()
        XCTAssertNil(res.urlRequest)
        XCTAssertNil(res.urlResponse)
    }

    func testCustomRequestURLRequestReturnsNil() {
        let req: any PapyrusRequest = CustomRequest()
        XCTAssertNil(req.urlRequest)
    }

    func testURLRequestBackedRequestReturnsSelf() throws {
        let urlRequest = URLRequest(url: try XCTUnwrap(URL(string: "https://example.com")))
        let req: any PapyrusRequest = urlRequest
        XCTAssertEqual(req.urlRequest, urlRequest)
    }

    // HTTPFields stores a Cookie value split into per-cookie fields; the
    // URLRequest bridge must reassemble them with "; " (RFC 6265), not the
    // generic comma join.
    func testURLRequestHeaderBridgePreservesCookieSeparator() throws {
        var fields = HTTPFields()
        fields[.cookie] = "a=1; b=2"
        fields[HTTPField.Name("X-Multi")!] = "one"
        fields.append(HTTPField(name: HTTPField.Name("X-Multi")!, value: "two"))

        var urlRequest = URLRequest(url: try XCTUnwrap(URL(string: "https://example.com")))
        urlRequest.headers = fields
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "Cookie"), "a=1; b=2")
        // Non-cookie duplicates use the generic HTTP list separator.
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "X-Multi"), "one, two")
    }

    // m11 endgame: header storage is `HTTPFields`, whose lookups are
    // case-insensitive by construction (HTTP/2 lowercases names on the wire).
    func testHeaderLookupIsCaseInsensitive() throws {
        let res: any PapyrusResponse = HeadersResponse(headers: [
            HTTPField.Name("content-type")!: "application/json",
            HTTPField.Name("X-Rate-Limit")!: "10",
        ])
        XCTAssertEqual(res.headers?[.contentType], "application/json")
        XCTAssertEqual(res.headers?[HTTPField.Name("CONTENT-TYPE")!], "application/json")
        XCTAssertEqual(res.headers?[HTTPField.Name("x-rate-limit")!], "10")
        XCTAssertNil(res.headers?[HTTPField.Name("X-Missing")!])
    }

    // Duplicate names (Set-Cookie) survive the representation: the plain
    // subscript comma-joins, `values:` returns each field.
    func testDuplicateHeaderNamesArePreserved() throws {
        var fields = HTTPFields()
        let setCookie = HTTPField.Name("Set-Cookie")!
        fields.append(HTTPField(name: setCookie, value: "a=1"))
        fields.append(HTTPField(name: setCookie, value: "b=2"))
        let res: any PapyrusResponse = HeadersResponse(headers: fields)
        XCTAssertEqual(res.headers?[values: setCookie], ["a=1", "b=2"])
        XCTAssertEqual(res.headers?[setCookie], "a=1, b=2")
    }

    // The 0.x stopgap subscript stays functional through its deprecation
    // window, now backed by HTTPFields.
    @available(*, deprecated)
    func testDeprecatedHeaderSubscriptStillWorks() {
        let res: any PapyrusResponse = HeadersResponse(headers: [
            HTTPField.Name("content-type")!: "application/json",
        ])
        XCTAssertEqual(res[header: "Content-Type"], "application/json")
        XCTAssertEqual(res[header: "CONTENT-TYPE"], "application/json")
        XCTAssertNil(res[header: "X-Missing"])
        // Invalid names can't exist as fields; the lookup just misses.
        XCTAssertNil(res[header: "not a token"])
    }

    @available(*, deprecated)
    func testHeaderSubscriptWithNilHeaders() {
        let res: any PapyrusResponse = CustomResponse()
        XCTAssertNil(res[header: "Content-Type"])
    }
}

private struct HeadersResponse: PapyrusResponse {
    var headers: HTTPFields?

    init(headers: HTTPFields?) {
        self.headers = headers
    }

    var request: (any PapyrusRequest)? { nil }
    var body: Data? { nil }
    var statusCode: Int? { 200 }
    var error: (any Error)? { nil }
}

private struct CustomResponse: PapyrusResponse {
    var request: (any PapyrusRequest)? { nil }
    var body: Data? { nil }
    var headers: HTTPFields? { nil }
    var statusCode: Int? { 200 }
    var error: (any Error)? { nil }
}

private struct CustomRequest: PapyrusRequest {
    var url: URL? = URL(string: "https://example.com")
    var method: String = "GET"
    var headers: HTTPFields = [:]
    var body: Data? = nil
}
