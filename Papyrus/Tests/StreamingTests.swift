import HTTPTypes
import XCTest
@testable import Papyrus

/// F-03 runtime: StreamingResponse, Provider.stream's chain traversal and
/// central tracking, lines parsing, and the mock factory.
final class StreamingTests: XCTestCase {

    private func collect(_ stream: AsyncThrowingStream<Data, Error>) async throws -> [Data] {
        var chunks: [Data] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }
        return chunks
    }

    // MARK: - Basic streaming through Provider

    func testChunksArriveInOrder() async throws {
        let service = ScriptedStreamingService(scripts: [.chunks(["he", "llo", "!"])])
        let provider = Provider(baseURL: "https://example.com", http: service)
        var req = provider.newBuilder(method: "GET", path: "big")
        let response = try await provider.stream(&req)

        XCTAssertEqual(response.statusCode, 200)
        let chunks = try await collect(response.chunks)
        XCTAssertEqual(chunks.map { String(decoding: $0, as: UTF8.self) }, ["he", "llo", "!"])
    }

    func testModifiersApplyToStreamRequests() async throws {
        let service = ScriptedStreamingService(scripts: [.chunks([])])
        let provider = Provider(baseURL: "https://example.com", http: service)
            .modifyRequests { try $0.addHeader("X-Trace", value: "1") }
        var req = provider.newBuilder(method: "GET", path: "big")
        _ = try await provider.stream(&req)

        XCTAssertEqual(service.lastRequest?.headers[HTTPField.Name("X-Trace")!], "1")
    }

    func testNonStreamingServiceThrowsNamedError() async throws {
        let provider = Provider(baseURL: "https://example.com", http: PlainService())
        var req = provider.newBuilder(method: "GET", path: "big")
        do {
            _ = try await provider.stream(&req)
            XCTFail("Expected an unsupported-service error")
        } catch let error as PapyrusError {
            XCTAssertTrue(error.message.contains("does not support streaming"))
            XCTAssertTrue(error.message.contains("PlainService"))
        }
    }

    // MARK: - Interceptor chain (decision 1)

    func testInterceptorsSeeStreamRequests() async throws {
        let service = ScriptedStreamingService(scripts: [.chunks(["x"])])
        let provider = Provider(baseURL: "https://example.com", http: service)
            .intercept { req, next in
                var req = req
                req.headers[HTTPField.Name("X-Auth")!] = "token"
                return try await next(req)
            }
        var req = provider.newBuilder(method: "GET", path: "big")
        _ = try await provider.stream(&req)

        XCTAssertEqual(service.lastRequest?.headers[HTTPField.Name("X-Auth")!], "token")
    }

    func testHeadBasedRetryCancelsAbandonedStream() async throws {
        // 503 head then 200: the retry interceptor calls next twice; the
        // first (abandoned) stream must be cancelled centrally.
        let cancels = CancelRecorder()
        let service = ScriptedStreamingService(
            scripts: [.status(503, chunks: ["stale"]), .chunks(["fresh"])],
            cancelRecorder: cancels
        )
        let retry = RetryInterceptor(
            policy: RetryPolicy(maxAttempts: 2, backoff: .fixed(0)),
            sleeper: { _ in },
            random: { 0 }
        )
        let provider = Provider(baseURL: "https://example.com", http: service, interceptors: [retry])
        var req = provider.newBuilder(method: "GET", path: "big")
        let response = try await provider.stream(&req)

        XCTAssertEqual(response.statusCode, 200)
        let chunks = try await collect(response.chunks)
        XCTAssertEqual(chunks.map { String(decoding: $0, as: UTF8.self) }, ["fresh"])
        XCTAssertEqual(cancels.cancelledStreams, [0])
    }

    func testWrappingViaReplacingSurvivesCentralCancellation() async throws {
        // The documented byte-observation pattern: an interceptor wraps
        // chunks with replacing(chunks:), which preserves the cancel handle
        // and tracker identity — the ORIGINAL transport must NOT be
        // cancelled as abandoned (found by the verification round's
        // adversarial review: a hand-built rebuild used to kill the
        // underlying stream).
        let cancels = CancelRecorder()
        let counted = CallCounter()
        let service = ScriptedStreamingService(scripts: [.chunks(["a", "b"])], cancelRecorder: cancels)
        let provider = Provider(baseURL: "https://example.com", http: service)
            .intercept { req, next in
                let res = try await next(req)
                guard let streaming = res as? StreamingResponse else { return res }
                let inner = streaming.chunks
                return streaming.replacing(chunks: AsyncThrowingStream { continuation in
                    let pump = Task {
                        do {
                            for try await chunk in inner {
                                counted.increment()
                                continuation.yield(chunk)
                            }
                            continuation.finish()
                        } catch {
                            continuation.finish(throwing: error)
                        }
                    }
                    continuation.onTermination = { _ in pump.cancel() }
                })
            }
        var req = provider.newBuilder(method: "GET", path: "big")
        let response = try await provider.stream(&req)

        let chunks = try await collect(response.chunks)
        XCTAssertEqual(chunks.map { String(decoding: $0, as: UTF8.self) }, ["a", "b"])
        XCTAssertEqual(counted.count, 2)
        // No cancellation: the wrapped response IS the created stream.
        XCTAssertEqual(cancels.cancelledStreams, [])
    }

    func testBufferedSubstitutionDowngradesToSingleChunk() async throws {
        let cancels = CancelRecorder()
        let service = ScriptedStreamingService(scripts: [.chunks(["live"])], cancelRecorder: cancels)
        let provider = Provider(baseURL: "https://example.com", http: service)
            .intercept { req, next in
                _ = try await next(req)
                return BufferedResponse(statusCode: 203, body: Data("cached".utf8))
            }
        var req = provider.newBuilder(method: "GET", path: "big")
        let response = try await provider.stream(&req)

        XCTAssertEqual(response.statusCode, 203)
        let chunks = try await collect(response.chunks)
        XCTAssertEqual(chunks.map { String(decoding: $0, as: UTF8.self) }, ["cached"])
        // The replaced live stream was cancelled centrally.
        XCTAssertEqual(cancels.cancelledStreams, [0])
    }

    func testBodilessSubstitutionAfterStreamCreationThrows() async throws {
        let cancels = CancelRecorder()
        let service = ScriptedStreamingService(scripts: [.chunks(["live"])], cancelRecorder: cancels)
        let provider = Provider(baseURL: "https://example.com", http: service)
            .intercept { req, next in
                _ = try await next(req)
                return BufferedResponse(statusCode: 200, body: nil)
            }
        var req = provider.newBuilder(method: "GET", path: "big")
        do {
            _ = try await provider.stream(&req)
            XCTFail("Expected a lost-stream error")
        } catch let error as PapyrusError {
            XCTAssertTrue(error.message.contains("losing the stream"))
        }
        XCTAssertEqual(cancels.cancelledStreams, [0])
    }

    func testShortCircuitWithoutStreamYieldsEmptyStream() async throws {
        // No stream was ever created — a defined, already-finished stream.
        let service = ScriptedStreamingService(scripts: [.chunks(["never"])])
        let provider = Provider(baseURL: "https://example.com", http: service)
            .intercept { _, _ in BufferedResponse(statusCode: 204, body: nil) }
        var req = provider.newBuilder(method: "GET", path: "big")
        let response = try await provider.stream(&req)

        XCTAssertEqual(response.statusCode, 204)
        let chunks = try await collect(response.chunks)
        XCTAssertTrue(chunks.isEmpty)
    }

    // MARK: - Head validation & metadata

    func testValidateJudgesTheHead() async throws {
        XCTAssertNoThrow(try StreamingResponse.mock(statusCode: 200, chunks: []).validate())
        XCTAssertThrowsError(try StreamingResponse.mock(statusCode: 404, chunks: []).validate()) { error in
            guard let error = error as? PapyrusError else {
                return XCTFail("Expected PapyrusError, got \(error)")
            }

            XCTAssertEqual(error.message, "Unsuccessful status code: 404.")
        }
    }

    func testExpectedContentLengthCaseInsensitive() {
        let response = StreamingResponse.mock(headers: [HTTPField.Name("content-length")!: "1234"], chunks: [])
        XCTAssertEqual(response.expectedContentLength, 1234)
    }

    // MARK: - lines

    func testLinesSplitAcrossChunks() async throws {
        // "a\nb" + "c\n" → "a", then "b" is held until "c\n" completes "bc".
        let response = StreamingResponse.mock(chunks: [Data("a\nb".utf8), Data("c\n".utf8)])
        var lines: [String] = []
        for try await line in response.lines {
            lines.append(line)
        }

        XCTAssertEqual(lines, ["a", "bc"])
    }

    func testLinesCRLFAndUnterminatedTail() async throws {
        let response = StreamingResponse.mock(chunks: [Data("one\r\ntwo\r\ntail".utf8)])
        var lines: [String] = []
        for try await line in response.lines {
            lines.append(line)
        }

        XCTAssertEqual(lines, ["one", "two", "tail"])
    }

    // MARK: - Cancellation & one-shot

    func testCancellingConsumerTaskEndsIteration() async throws {
        // An endless fake stream: cancelling the consuming task ends the
        // for-await loop (#36 partial resolution).
        let endless = AsyncThrowingStream<Data, Error> { continuation in
            let feeder = Task {
                while !Task.isCancelled {
                    continuation.yield(Data([0x78]))
                    try? await Task.sleep(nanoseconds: 1_000_000)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in feeder.cancel() }
        }
        let response = StreamingResponse(statusCode: 200, headers: nil, chunks: endless)

        let consumed = expectation(description: "consumer ended")
        let consumer = Task {
            var count = 0
            for try await _ in response.chunks {
                count += 1
                if count == 3 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
            consumed.fulfill()
        }

        await fulfillment(of: [consumed], timeout: 5)
        _ = try? await consumer.value
    }

    func testChunksAreOneShot() async throws {
        let response = StreamingResponse.mock(chunks: [Data("once".utf8)])
        let first = try await collect(response.chunks)
        XCTAssertEqual(first.count, 1)

        let second = try await collect(response.chunks)
        XCTAssertTrue(second.isEmpty)
    }

    func testMockFactoryShapesHead() {
        let response = StreamingResponse.mock(statusCode: 418, headers: [HTTPField.Name("X")!: "y"], chunks: [])
        XCTAssertEqual(response.statusCode, 418)
        XCTAssertEqual(response.headers?[HTTPField.Name("x")!], "y")
    }

    // MARK: - body: `get throws` (1.0)

    // Flip of the 0.x pin: `body` used to return nil (with a debug-only
    // assertion inside the chain); with SE-0310 it now throws everywhere —
    // the head-only lie is gone from the type.
    func testBodyAccessAlwaysThrows() {
        let response = StreamingResponse.mock(chunks: [Data("x".utf8)])
        XCTAssertThrowsError(try response.body) { error in
            guard let error = error as? PapyrusError else {
                XCTFail("Expected a PapyrusError, got \(error).")
                return
            }

            XCTAssertTrue(error.message.contains("no buffered body"))
        }
    }

    // F-02 interplay: on a streaming head the throwing body means "nothing
    // buffered to decode" — validate(errorType:) must fall back to exactly
    // validate()'s untyped error, never surface the body error.
    func testValidateErrorTypeOnStreamingHeadFallsBackToUntypedError() {
        struct Payload: Decodable, Sendable { let message: String }

        let head = StreamingResponse.mock(statusCode: 404, chunks: [])
        XCTAssertThrowsError(try head.validate(errorType: Payload.self, using: JSONDecoder())) { error in
            guard let error = error as? PapyrusError else {
                XCTFail("Expected the untyped PapyrusError, got \(error).")
                return
            }

            XCTAssertEqual(error.message, "Unsuccessful status code: 404.")
        }
    }

    // decodeError has no fallback by contract — the body throw propagates.
    func testDecodeErrorOnStreamingHeadPropagatesBodyError() {
        let head = StreamingResponse.mock(statusCode: 500, chunks: [])
        XCTAssertThrowsError(try head.decodeError(String.self, using: JSONDecoder())) { error in
            guard let error = error as? PapyrusError else {
                XCTFail("Expected a PapyrusError, got \(error).")
                return
            }

            XCTAssertTrue(error.message.contains("no buffered body"))
        }
    }
}

// MARK: - Fakes

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return _count
    }

    func increment() {
        lock.lock()
        _count += 1
        lock.unlock()
    }
}

private final class CancelRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled: [Int] = []

    var cancelledStreams: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return _cancelled
    }

    func record(_ index: Int) {
        lock.lock()
        _cancelled.append(index)
        lock.unlock()
    }
}

/// Streams scripted responses in order (repeating the last), recording
/// requests and per-stream cancellations.
private final class ScriptedStreamingService: StreamingHTTPService, @unchecked Sendable {
    enum Script {
        case chunks([String])
        case status(Int, chunks: [String])

        var statusCode: Int {
            if case .status(let code, _) = self { code } else { 200 }
        }

        var chunkStrings: [String] {
            switch self {
            case .chunks(let strings), .status(_, chunks: let strings): strings
            }
        }
    }

    private let lock = NSLock()
    private let scripts: [Script]
    private let cancelRecorder: CancelRecorder?
    private var callCount = 0
    private var _lastRequest: (any PapyrusRequest)?

    var lastRequest: (any PapyrusRequest)? {
        lock.lock()
        defer { lock.unlock() }
        return _lastRequest
    }

    init(scripts: [Script], cancelRecorder: CancelRecorder? = nil) {
        self.scripts = scripts
        self.cancelRecorder = cancelRecorder
    }

    func stream(_ req: any PapyrusRequest) async throws -> StreamingResponse {
        lock.lock()
        let index = callCount
        callCount += 1
        _lastRequest = req
        lock.unlock()

        let script = scripts[Swift.min(index, scripts.count - 1)]
        let recorder = cancelRecorder
        return StreamingResponse(
            statusCode: script.statusCode,
            headers: nil,
            chunks: AsyncThrowingStream { continuation in
                for chunk in script.chunkStrings {
                    continuation.yield(Data(chunk.utf8))
                }
                continuation.finish()
            },
            cancel: { recorder?.record(index) }
        )
    }

    func build(method: String, url: URL, headers: HTTPFields, body: Data?) -> any PapyrusRequest {
        FakeRequest(url: url, method: method, headers: headers, body: body)
    }

    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        BufferedResponse(statusCode: 200, body: nil)
    }

    func request(_ req: any PapyrusRequest, completionHandler: @escaping (any PapyrusResponse) -> Void) {
        completionHandler(BufferedResponse(statusCode: 200, body: nil))
    }
}

private final class PlainService: HTTPService, @unchecked Sendable {
    func build(method: String, url: URL, headers: HTTPFields, body: Data?) -> any PapyrusRequest {
        FakeRequest(url: url, method: method, headers: headers, body: body)
    }

    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        BufferedResponse(statusCode: 200, body: nil)
    }

    func request(_ req: any PapyrusRequest, completionHandler: @escaping (any PapyrusResponse) -> Void) {
        completionHandler(BufferedResponse(statusCode: 200, body: nil))
    }
}

private struct FakeRequest: PapyrusRequest {
    var url: URL?
    var method: String
    var headers: HTTPFields
    var body: Data?
}

private struct BufferedResponse: PapyrusResponse {
    var request: (any PapyrusRequest)? = nil
    var statusCode: Int?
    var body: Data?
    var headers: HTTPFields? = nil
    var error: (any Error)? = nil

    init(statusCode: Int?, body: Data?) {
        self.statusCode = statusCode
        self.body = body
    }
}
