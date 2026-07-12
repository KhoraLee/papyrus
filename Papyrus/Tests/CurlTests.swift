import HTTPTypes
import XCTest
@testable import Papyrus


final class CurlTests: XCTestCase {
    func testConvertPath() throws {
        let req = RequestBuilder(baseURL: "foo/", method: "bar", path: "baz")

        let request = try TestRequest(from: req)

        // Assert Multi Line
        XCTAssertEqual(request.curl(sortedHeaders: true), """
        curl 'foo/baz' \\
        -X bar
        """)
    }

    // Duplicate fields collapse to one -H per name, joined like the wire
    // ("; " for Cookie): curl only sends the last of duplicate -H names,
    // so per-field emission would misrepresent the request.
    func testConvertDuplicateFieldsJoinPerName() throws {
        var fields = HTTPFields()
        fields[.cookie] = "a=1; b=2"
        fields.append(HTTPField(name: HTTPField.Name("X-Multi")!, value: "one"))
        fields.append(HTTPField(name: HTTPField.Name("X-Multi")!, value: "two"))
        let request = TestRequest(
            method: "GET",
            url: URL(string: "foo/baz"),
            headers: fields,
            body: nil
        )

        XCTAssertEqual(request.curl(sortedHeaders: true), """
        curl 'foo/baz' \\
        -X GET \\
        -H 'Cookie: a=1; b=2' \\
        -H 'X-Multi: one, two'
        """)
    }

    func testConvertHeaders() async throws {
        var req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        try req.addHeader("Hello", value: "There")
        try req.addHeader("High", value: "Ground")

        let request = try TestRequest(from: req)

        let normalizedCurl = request.curl(sortedHeaders: true)

        XCTAssertEqual(normalizedCurl, """
        curl 'foo/baz' \\
        -X GET \\
        -H 'Hello: There' \\
        -H 'High: Ground'
        """)
    }

    func testConvertMultipart() throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = MultipartEncoder(boundary: UUID().uuidString)
        req.requestBodyEncoder = encoder
        try req.addField("a", value: Part(data: Data("one".utf8), fileName: "one.txt", mimeType: "text/plain"))
        try req.addField("b", value: Part(data: Data("two".utf8)))

        let request = try TestRequest(from: req)

        XCTAssertEqual(request.curl(sortedHeaders: true), """
        curl 'foo/baz' \\
        -X bar \\
        -H 'Content-Length: 266' \\
        -H 'Content-Type: multipart/form-data; boundary=\(encoder.boundary)' \\
        -d '--\(encoder.boundary)\r
        Content-Disposition: form-data; name="a"; filename="one.txt"\r
        Content-Type: text/plain\r
        \r
        one\r
        --\(encoder.boundary)\r
        Content-Disposition: form-data; name="b"\r
        \r
        two\r
        --\(encoder.boundary)--\r
        '
        """)
    }

    func testConvertJSON() async throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        req.requestBodyEncoder = encoder
        try req.addField("a", value: "one")
        try req.addField("b", value: "two")

        let request = try TestRequest(from: req)

        let s = """
        curl 'foo/baz' \\
        -X bar \\
        -H 'Content-Length: 32' \\
        -H 'Content-Type: application/json' \\
        -d '{
          "a" : "one",
          "b" : "two"
        }'
        """

        XCTAssertEqual(request.curl(sortedHeaders: true), s)
    }

    func testConvertURLForm() async throws {
        var req = RequestBuilder(baseURL: "foo/", method: "bar", path: "/baz")
        req.requestBodyEncoder = URLEncodedFormEncoder()
        try req.addField("a", value: "one")
        try req.addField("b", value: "two")

        let request = try TestRequest(from: req)

        let normalizedCurl = request.curl(sortedHeaders: true)
            .replacingOccurrences(of: "b=two&a=one", with: "a=one&b=two")

        XCTAssertEqual(normalizedCurl, """
        curl 'foo/baz' \\
        -X bar \\
        -H 'Content-Length: 11' \\
        -H 'Content-Type: application/x-www-form-urlencoded' \\
        -d 'a=one&b=two'
        """)
    }

    func testInterceptorAlways() async throws {
        var req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        req.addQuery("Hello", value: "There")
        try req.addHeader("High", value: "Ground")
        let request = try TestRequest(from: req)

        let message: ResourceMutex<String?> = .init(resource: nil)

        let logger = CurlLogger(when: .always, using: { value in
            message.withLock { resource in
                resource = value
            }
        })

        _ = try await logger.intercept(req: request) { req in
            return TestResponse(request: req)
        }
        
        message.withLock { resource in
            XCTAssertNotNil(resource, "Logger did not output")

            guard let resource else { return }

            XCTAssertEqual(resource, """
            curl 'foo/baz?Hello=There' \\
            -X GET \\
            -H 'High: Ground'
            """)
        }
    }

    func testInterceptorOnError() async throws {
        var req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        req.addQuery("Hello", value: "There")
        try req.addHeader("High", value: "Ground")
        let request = try TestRequest(from: req)

        let message: ResourceMutex<String?> = .init(resource: nil)

        let logger = CurlLogger(when: .onError, using: { value in
            message.withLock { resource in
                resource = value
            }
        })

        _ = try? await logger.intercept(req: request) { req in
            throw PapyrusError("")
        }

        message.withLock { resource in
            XCTAssertNotNil(resource, "Logger did not output")
            guard let resource else { return }
            XCTAssertEqual(resource, """
            curl 'foo/baz?Hello=There' \\
            -X GET \\
            -H 'High: Ground'
            """)
        }
    }

    func testInterceptorOnErrorNoError() async throws {
        var req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        req.addQuery("Hello", value: "There")
        try req.addHeader("High", value: "Ground")

        let request = try TestRequest(from: req)

        let message: ResourceMutex<String?> = .init(resource: nil)

        let logger = CurlLogger(when: .onError, using: { value in
            message.withLock { resource in
                resource = value
            }
        })

        _ = try await logger.intercept(req: request) { req in
            return TestResponse(request: req)
        }

        message.withLock { resource in
            XCTAssertNil(resource, "Logger did output")
        }
    }

    // m17: the standard URLSession service never throws — failures arrive on
    // response.error / statusCode, so .onError must fire on those too.
    func testInterceptorOnErrorResponseError() async throws {
        var req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        try req.addHeader("High", value: "Ground")
        let request = try TestRequest(from: req)

        let message: ResourceMutex<String?> = .init(resource: nil)
        let logger = CurlLogger(when: .onError, using: { value in
            message.withLock { $0 = value }
        })

        _ = try await logger.intercept(req: request) { req in
            TestResponse(request: req, error: PapyrusError("boom"))
        }

        message.withLock { resource in
            XCTAssertNotNil(resource, "Logger did not fire on response.error")
        }
    }

    func testInterceptorOnErrorNon2xxStatus() async throws {
        let req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        let request = try TestRequest(from: req)

        let message: ResourceMutex<String?> = .init(resource: nil)
        let logger = CurlLogger(when: .onError, using: { value in
            message.withLock { $0 = value }
        })

        _ = try await logger.intercept(req: request) { req in
            TestResponse(request: req, statusCode: 500)
        }

        message.withLock { resource in
            XCTAssertNotNil(resource, "Logger did not fire on non-2xx status")
        }
    }

    func testInterceptorOnErrorSuccessStatusStaysQuiet() async throws {
        let req = RequestBuilder(baseURL: "foo/", method: "GET", path: "/baz")
        let request = try TestRequest(from: req)

        let message: ResourceMutex<String?> = .init(resource: nil)
        let logger = CurlLogger(when: .onError, using: { value in
            message.withLock { $0 = value }
        })

        _ = try await logger.intercept(req: request) { req in
            TestResponse(request: req, statusCode: 204)
        }

        message.withLock { resource in
            XCTAssertNil(resource, "Logger fired on a successful response")
        }
    }
}

private struct TestResponse: PapyrusResponse {
    var request: (any PapyrusRequest)? = nil
    var body: Data? = nil
    var headers: HTTPFields? = nil
    var statusCode: Int? = nil
    var error: (any Error)? = nil
}

private struct TestRequest: PapyrusRequest {
    var method: String
    var url: URL?
    var headers: HTTPFields
    var body: Data?

    init(method: String, url: URL?, headers: HTTPFields, body: Data?) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }

    init(from builder: RequestBuilder) throws {
        let url = try builder.fullURL()
        let (body, headers) = try builder.bodyAndHeaders()

        self.init(
            method: builder.method,
            url: url,
            headers: headers,
            body: body
        )
    }
}
