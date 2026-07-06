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
