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

    // m11: HTTP/2 delivers header names lowercased — lookups must not depend on casing.
    func testHeaderSubscriptIsCaseInsensitive() {
        let res: any PapyrusResponse = HeadersResponse(headers: [
            "content-type": "application/json",
            "X-Rate-Limit": "10",
        ])
        XCTAssertEqual(res[header: "Content-Type"], "application/json")
        XCTAssertEqual(res[header: "CONTENT-TYPE"], "application/json")
        XCTAssertEqual(res[header: "x-rate-limit"], "10")
        XCTAssertNil(res[header: "X-Missing"])
    }

    func testHeaderSubscriptWithNilHeaders() {
        let res: any PapyrusResponse = CustomResponse()
        XCTAssertNil(res[header: "Content-Type"])
    }
}

private struct HeadersResponse: PapyrusResponse {
    var headers: [String: String]?

    init(headers: [String: String]?) {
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
    var headers: [String: String]? { nil }
    var statusCode: Int? { 200 }
    var error: (any Error)? { nil }
}

private struct CustomRequest: PapyrusRequest {
    var url: URL? = URL(string: "https://example.com")
    var method: String = "GET"
    var headers: [String: String] = [:]
    var body: Data? = nil
}
