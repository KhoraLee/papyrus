import HTTPTypes
import XCTest
@testable import Papyrus
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// F-03 URLSession integration: the delegate bridge over a URLProtocol
/// stub. Boundary assertions use generous inter-chunk delays (no-delay
/// merges are URLSession's prerogative — 07-08/07-12 실증); assertions on
/// backpressure test the suspend/resume CALLS via injected hooks, since
/// delivery stops are unobservable under URLProtocol (실증 ②).
final class StreamingURLSessionTests: XCTestCase {

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func request(_ path: String) -> URLRequest {
        URLRequest(url: URL(string: "https://stub.example\(path)")!)
    }

    override func tearDown() {
        ScriptedURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - Integrity, head-first, incrementality

    func testIntegrityAndHeadArrivesBeforeBody() async throws {
        ScriptedURLProtocol.script = .init(
            statusCode: 201,
            headers: ["Content-Length": "9"],
            chunks: [Data("abc".utf8), Data("def".utf8), Data("ghi".utf8)],
            interChunkDelay: 0.05
        )

        let session = makeSession()
        let response = try await session.stream(StubRequest(url: request("/f").url))

        // Head available before any chunk was consumed.
        XCTAssertEqual(response.statusCode, 201)
        XCTAssertEqual(response.expectedContentLength, 9)

        var collected = Data()
        for try await chunk in response.chunks {
            collected.append(chunk)
        }
        XCTAssertEqual(String(decoding: collected, as: UTF8.self), "abcdefghi")
    }

    func testChunksArriveIncrementally() async throws {
        // 0.3s spacing: per the 07-12 measurements delegate callbacks stay
        // 1:1 with didLoad at this cadence (no merging observed).
        ScriptedURLProtocol.script = .init(
            chunks: [Data("one".utf8), Data("two".utf8), Data("three".utf8)],
            interChunkDelay: 0.3
        )

        let session = makeSession()
        let response = try await session.stream(StubRequest(url: request("/inc").url))

        var chunks: [String] = []
        for try await chunk in response.chunks {
            chunks.append(String(decoding: chunk, as: UTF8.self))
        }
        XCTAssertEqual(chunks, ["one", "two", "three"])
    }

    func testSparseStreamEmitsImmediately() async throws {
        // Decision 2 pinned: a tiny first chunk followed by a long gap must
        // arrive right away — no accumulation stall (the SSE case).
        ScriptedURLProtocol.script = .init(
            chunks: [Data("heartbeat".utf8), Data("end".utf8)],
            interChunkDelay: 2.0
        )

        let session = makeSession()
        let started = Date()
        let response = try await session.stream(StubRequest(url: request("/sse").url))

        var iterator = response.chunks.makeAsyncIterator()
        let first = try await iterator.next()
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertEqual(first.map { String(decoding: $0, as: UTF8.self) }, "heartbeat")
        XCTAssertLessThan(elapsed, 1.5, "first chunk stalled — accumulation regression")

        // Drain so the protocol finishes cleanly.
        while try await iterator.next() != nil {}
    }

    func testOversizedCallbackIsSplit() async throws {
        // A single 64KiB+1 delivery must be split (cap per yield, not
        // accumulation).
        let big = Data(repeating: 0x61, count: StreamingBridge.maxChunkLength + 1)
        ScriptedURLProtocol.script = .init(chunks: [big], interChunkDelay: 0)

        let session = makeSession()
        let response = try await session.stream(StubRequest(url: request("/big").url))

        var sizes: [Int] = []
        var total = 0
        for try await chunk in response.chunks {
            sizes.append(chunk.count)
            total += chunk.count
        }
        XCTAssertEqual(total, big.count)
        XCTAssertTrue(sizes.allSatisfy { $0 <= StreamingBridge.maxChunkLength }, "chunk exceeded the split cap: \(sizes)")
        XCTAssertGreaterThanOrEqual(sizes.count, 2)
    }

    // MARK: - Errors, fallback path

    func testErrorBeforeHeadThrowsFromStream() async throws {
        ScriptedURLProtocol.script = .init(failImmediately: true)

        let session = makeSession()
        do {
            _ = try await session.stream(StubRequest(url: request("/refused").url))
            XCTFail("Expected stream() to throw")
        } catch {
            // The scripted failure surfaces (wrapped by URLSession as
            // URLError on Darwin).
        }
    }

    func testCompanionSessionFallbackStreams() async throws {
        // iOS 13–14 / Linux attachment path, forced on modern OSes.
        ScriptedURLProtocol.script = .init(
            chunks: [Data("fall".utf8), Data("back".utf8)],
            interChunkDelay: 0.05
        )

        let session = makeSession()
        let response = try await session.stream(
            StubRequest(url: request("/fallback").url),
            forcingCompanionSession: true
        )

        var collected = Data()
        for try await chunk in response.chunks {
            collected.append(chunk)
        }
        XCTAssertEqual(String(decoding: collected, as: UTF8.self), "fallback")
    }

    // MARK: - Backpressure watermarks (bridge-level, injected hooks)

    func testWatermarksDriveSuspendAndResumeCalls() async throws {
        let events = EventRecorder()
        let bridge = StreamingBridge(
            highWaterMark: 10,
            lowWaterMark: 4,
            suspendHook: { _ in events.record("suspend") },
            resumeHook: { _ in events.record("resume") }
        )
        let session = URLSession.shared
        let dummyTask = session.dataTask(with: request("/dummy"))
        bridge.adopt(task: dummyTask)

        // Feed 12 bytes without a consumer: crosses the 10-byte high water.
        bridge.urlSession(session, dataTask: dummyTask, didReceive: Data(repeating: 1, count: 6))
        XCTAssertEqual(events.events, [])
        bridge.urlSession(session, dataTask: dummyTask, didReceive: Data(repeating: 2, count: 6))
        XCTAssertEqual(events.events, ["suspend"])

        // Drain: 12 → 6 (above low water, no resume) → 0 (resume).
        _ = try await bridge.nextChunk()
        XCTAssertEqual(events.events, ["suspend"])
        _ = try await bridge.nextChunk()
        XCTAssertEqual(events.events, ["suspend", "resume"])
    }

    func testBridgeDeliversCompletionAfterDrain() async throws {
        let bridge = StreamingBridge()
        let session = URLSession.shared
        let dummyTask = session.dataTask(with: request("/dummy"))
        bridge.adopt(task: dummyTask)

        bridge.urlSession(session, dataTask: dummyTask, didReceive: Data("tail".utf8))
        bridge.urlSession(session, task: dummyTask, didCompleteWithError: nil)

        let first = try await bridge.nextChunk()
        XCTAssertEqual(first.map { String(decoding: $0, as: UTF8.self) }, "tail")
        let second = try await bridge.nextChunk()
        XCTAssertNil(second)
    }

    func testBridgeSurfacesMidStreamError() async throws {
        let bridge = StreamingBridge()
        let session = URLSession.shared
        let dummyTask = session.dataTask(with: request("/dummy"))
        bridge.adopt(task: dummyTask)

        bridge.urlSession(session, task: dummyTask, didCompleteWithError: URLError(.networkConnectionLost))

        do {
            _ = try await bridge.nextChunk()
            XCTFail("Expected the transport error")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .networkConnectionLost)
        }
    }
}

// MARK: - Stub transport

private struct StubRequest: PapyrusRequest {
    var url: URL?
    var method: String = "GET"
    var headers: HTTPFields = [:]
    var body: Data? = nil

    init(url: URL?) {
        self.url = url
    }
}

private final class EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [String] = []

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _events
    }

    func record(_ event: String) {
        lock.lock()
        _events.append(event)
        lock.unlock()
    }
}

/// Serves one scripted response per test (head, then chunks with optional
/// delays). Assertions never depend on stopLoading/completion ordering
/// (07-12 실증 ①).
final class ScriptedURLProtocol: URLProtocol, @unchecked Sendable {
    struct Script {
        var statusCode: Int = 200
        // Stub-side representation: feeds HTTPURLResponse(headerFields:).
        var headers: [String: String] = [:]
        var chunks: [Data] = []
        var interChunkDelay: TimeInterval = 0
        var failImmediately = false
    }

    private static let lock = NSLock()
    private static var _script = Script()

    static var script: Script {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _script
        }
        set {
            lock.lock()
            _script = newValue
            lock.unlock()
        }
    }

    static func reset() {
        script = Script()
    }

    private let stopped = NSLock()
    private var _isStopped = false
    private var isStopped: Bool {
        stopped.lock()
        defer { stopped.unlock() }
        return _isStopped
    }

    // Client callbacks must come from the loading thread's runloop —
    // dispatching them from a GCD queue makes URLSession coalesce every
    // didLoad until completion (observed: all chunks merged into one
    // delegate callback).
    private var pendingChunks: [Data] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let script = Self.script

        if script.failImmediately {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }

        // A Content-Type is always present: without one, URLSession's MIME
        // sniffing buffers the initial bytes and coalesces delivery (found
        // while writing these tests; documented on URLSession.stream).
        var headers = ["Content-Type": "application/octet-stream"]
        for (key, value) in script.headers {
            headers[key] = value
        }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: script.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)

        pendingChunks = script.chunks
        emitStep()
    }

    @objc private func emitStep() {
        guard !isStopped else { return }

        guard !pendingChunks.isEmpty else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        let chunk = pendingChunks.removeFirst()
        client?.urlProtocol(self, didLoad: chunk)

        let delay = Self.script.interChunkDelay
        if delay > 0 {
            perform(#selector(emitStep), with: nil, afterDelay: delay)
        } else {
            emitStep()
        }
    }

    override func stopLoading() {
        stopped.lock()
        _isStopped = true
        stopped.unlock()
        NSObject.cancelPreviousPerformRequests(withTarget: self)
    }
}
