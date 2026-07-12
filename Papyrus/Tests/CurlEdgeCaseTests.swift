import HTTPTypes
import XCTest
@testable import Papyrus

/// Characterization tests pinning the exact output of `PapyrusRequest.curl()`
/// for representative and edge-case requests.
final class CurlEdgeCaseTests: XCTestCase {
    func testRepresentativeRequestWithQueryHeadersAndJSONBody() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "todos")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        req.requestBodyEncoder = encoder
        req.addQuery("page", value: 1)
        try req.addHeader("xCustom", value: "1")
        try req.addField("a", value: "one")
        try req.addField("b", value: "two")

        let request = try TestRequest(from: req)

        XCTAssertEqual(request.curl(sortedHeaders: true), """
        curl 'https://example.com/todos?page=1' \\
        -X POST \\
        -H 'Content-Length: 21' \\
        -H 'Content-Type: application/json' \\
        -H 'X-Custom: 1' \\
        -d '{"a":"one","b":"two"}'
        """)
    }

    func testHeaderValueWithSingleQuoteIsShellEscaped() throws {
        // A single quote inside a header value must not terminate the
        // surrounding quoting; it is escaped with the standard POSIX
        // `'\''` sequence so the emitted command stays a valid shell
        // command.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "todos")
        try req.addHeader("note", value: "it's")

        let request = try TestRequest(from: req)

        XCTAssertEqual(request.curl(sortedHeaders: true), """
        curl 'https://example.com/todos' \\
        -X GET \\
        -H 'Note: it'\\''s'
        """)
    }

    func testBodyWithSingleQuoteIsShellEscaped() throws {
        // Same for -d: single quotes in the body are `'\''`-escaped.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "todos")
        try req.addField("time", value: "o'clock")

        let request = try TestRequest(from: req)

        XCTAssertEqual(request.curl(sortedHeaders: true), """
        curl 'https://example.com/todos' \\
        -X POST \\
        -H 'Content-Length: 18' \\
        -H 'Content-Type: application/json' \\
        -d '{"time":"o'\\''clock"}'
        """)
    }
}

private struct TestRequest: PapyrusRequest {
    var method: String
    var url: URL?
    var headers: HTTPFields
    var body: Data?

    init(from builder: RequestBuilder) throws {
        self.method = builder.method
        self.url = try builder.fullURL()
        (self.body, self.headers) = try builder.bodyAndHeaders()
    }
}
