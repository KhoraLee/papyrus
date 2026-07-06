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
        req.addHeader("xCustom", value: "1")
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

    func testHeaderValueWithSingleQuoteIsNotShellEscaped() throws {
        // NOTE: current behavior — audit m14. curl() performs no shell
        // escaping, so a single quote inside a header value terminates the
        // surrounding quoting and the emitted command is not a valid/safe
        // shell command.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "todos")
        req.addHeader("note", value: "it's")

        let request = try TestRequest(from: req)

        XCTAssertEqual(request.curl(sortedHeaders: true), """
        curl 'https://example.com/todos' \\
        -X GET \\
        -H 'Content-Length: 0' \\
        -H 'Content-Type: application/json' \\
        -H 'Note: it's'
        """)
    }

    func testBodyWithSingleQuoteIsNotShellEscaped() throws {
        // NOTE: current behavior — audit m14. Same for -d: the body is
        // interpolated verbatim between single quotes.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "todos")
        try req.addField("time", value: "o'clock")

        let request = try TestRequest(from: req)

        XCTAssertEqual(request.curl(sortedHeaders: true), """
        curl 'https://example.com/todos' \\
        -X POST \\
        -H 'Content-Length: 18' \\
        -H 'Content-Type: application/json' \\
        -d '{"time":"o'clock"}'
        """)
    }
}

private struct TestRequest: PapyrusRequest {
    var method: String
    var url: URL?
    var headers: [String: String]
    var body: Data?

    init(from builder: RequestBuilder) throws {
        self.method = builder.method
        self.url = try builder.fullURL()
        (self.body, self.headers) = try builder.bodyAndHeaders()
    }
}
