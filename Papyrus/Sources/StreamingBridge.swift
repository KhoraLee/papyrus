import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - URLSession streaming (F-03, delegate-based)

extension URLSession: StreamingHTTPService {
    /// Streams the response body at transport-arrival boundaries
    /// (decision 2 — no batching: a 100B/5s SSE heartbeat is delivered
    /// immediately; single callbacks over 64KiB are SPLIT, a per-yield
    /// memory bound, never accumulated).
    ///
    /// Delegate attachment (decision 3): on Darwin 15+ (macOS 12, iOS 15,
    /// tvOS 15, watchOS 8) the task keeps this session — connection pool,
    /// configuration, and session delegate compose with the internal
    /// per-task bridge. On iOS 13–14 AND every corelibs platform (Linux —
    /// where `task.delegate` is a silent no-op, verified 07-12) a
    /// companion session with this session's configuration carries the
    /// bridge; note the ORIGINAL session's delegate (TLS pinning etc.) is
    /// not consulted on that path.
    ///
    /// Backpressure is best-effort: an unbounded internal buffer with
    /// `task.suspend()` at a 4MiB high-water mark and `resume()` at 1MiB —
    /// effective against real socket loads ("a suspended task produces no
    /// network traffic"), a no-op under URLProtocol stubs and custom
    /// protocols (verified 07-12).
    ///
    /// > Note: when a response carries no `Content-Type`, URLSession's MIME
    /// > sniffing buffers the initial bytes before the first delegate
    /// > delivery (observed on Darwin: small bodies coalesce entirely).
    /// > Streaming servers virtually always send one (`text/event-stream`,
    /// > `application/octet-stream`); chunk boundaries are then preserved.
    public func stream(_ req: any PapyrusRequest) async throws -> StreamingResponse {
        try await stream(req, forcingCompanionSession: false)
    }

    /// `forcingCompanionSession` exists for tests: CI has no iOS 13–14, so
    /// the fallback attachment path is exercised by forcing it on modern
    /// OSes.
    func stream(
        _ req: any PapyrusRequest,
        forcingCompanionSession: Bool,
        bridge: StreamingBridge = StreamingBridge()
    ) async throws -> StreamingResponse {
        guard let urlRequest = req.urlRequest ?? req.makeURLRequest() else {
            throw PapyrusError("Unable to create a URLRequest from \(req); it has no url.")
        }

        let task: URLSessionDataTask
#if canImport(FoundationNetworking)
        // corelibs: task.delegate exists on 6.0+ but callbacks are never
        // dispatched to it (silent no-op) — the companion session is the
        // only working path.
        task = bridge.attachCompanionSession(configuration: configuration, request: urlRequest)
#else
        if !forcingCompanionSession, #available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) {
            task = dataTask(with: urlRequest)
            task.delegate = bridge
        } else {
            task = bridge.attachCompanionSession(configuration: configuration, request: urlRequest)
        }
#endif
        bridge.adopt(task: task)
        task.resume()

        let head = try await bridge.head()
        return StreamingResponse(
            statusCode: head.statusCode,
            headers: head.headers,
            chunks: AsyncThrowingStream(unfolding: { try await bridge.nextChunk() }),
            cancel: { bridge.cancel() }
        )
    }
}

/// The internal data-task delegate that turns URLSession callbacks into a
/// head continuation and a pull-based chunk source (F-03 §3, 2026-07-12
/// delegate redesign).
///
/// Callbacks arrive on URLSession's own serial delegate queue — never
/// assume a fixed thread; every piece of state lives under the lock.
/// Unimplemented delegate methods (TLS challenges, redirects) fall through
/// to the session delegate on the `task.delegate` path.
final class StreamingBridge: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// Split cap for a single yielded chunk (a memory bound per yield —
    /// NOT an accumulation target).
    static let maxChunkLength = 64 * 1024

    private let lock = NSLock()
    private var buffer: [Data] = []
    private var bufferedBytes = 0
    private var headState: HeadState = .pending
    private var completion: Result<Void, any Error>?
    private var chunkWaiter: CheckedContinuation<Data?, any Error>?
    private var task: URLSessionTask?
    private var companionSession: URLSession?
    private var suspendedForBackpressure = false
    private var cancelled = false

    // Watermarks and suspension hooks, injectable for deterministic tests
    // (delivery-stops assertions are impossible under URLProtocol —
    // verified 07-12 — so tests assert the CALLS).
    private let highWaterMark: Int
    private let lowWaterMark: Int
    private let suspendHook: @Sendable (URLSessionTask) -> Void
    private let resumeHook: @Sendable (URLSessionTask) -> Void

    private enum HeadState {
        case pending
        case waiting(CheckedContinuation<(statusCode: Int?, headers: [String: String]?), any Error>)
        case received(statusCode: Int?, headers: [String: String]?)
        case failed(any Error)
        case delivered
    }

    init(
        highWaterMark: Int = 4 << 20,
        lowWaterMark: Int = 1 << 20,
        suspendHook: @escaping @Sendable (URLSessionTask) -> Void = { $0.suspend() },
        resumeHook: @escaping @Sendable (URLSessionTask) -> Void = { $0.resume() }
    ) {
        self.highWaterMark = highWaterMark
        self.lowWaterMark = lowWaterMark
        self.suspendHook = suspendHook
        self.resumeHook = resumeHook
    }

    // MARK: Wiring

    /// Creates the fallback companion session (iOS 13–14, Linux) and its
    /// task. The session retains this bridge as its delegate until
    /// invalidated on completion.
    func attachCompanionSession(configuration: URLSessionConfiguration, request: URLRequest) -> URLSessionDataTask {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        lock.lock()
        companionSession = session
        lock.unlock()
        return session.dataTask(with: request)
    }

    func adopt(task: URLSessionTask) {
        lock.lock()
        self.task = task
        lock.unlock()
    }

    /// Awaits the response head; an error that beats the head (connection
    /// refused) throws out of `stream()` itself.
    func head() async throws -> (statusCode: Int?, headers: [String: String]?) {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            switch headState {
            case .pending:
                headState = .waiting(continuation)
                lock.unlock()
            case .received(let statusCode, let headers):
                headState = .delivered
                lock.unlock()
                continuation.resume(returning: (statusCode, headers))
            case .failed(let error):
                headState = .delivered
                lock.unlock()
                continuation.resume(throwing: error)
            case .waiting, .delivered:
                lock.unlock()
                continuation.resume(throwing: PapyrusError("StreamingBridge.head() may only be awaited once."))
            }
        }
    }

    /// The pull source behind `chunks` (`AsyncThrowingStream(unfolding:)`).
    /// Cancellation of the consuming task cancels the transport (#36).
    func nextChunk() async throws -> Data? {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if !buffer.isEmpty {
                    let chunk = buffer.removeFirst()
                    bufferedBytes -= chunk.count
                    let resumeTask = drainedBelowLowWaterLocked()
                    let task = self.task
                    lock.unlock()
                    if resumeTask, let task {
                        resumeHook(task)
                    }
                    continuation.resume(returning: chunk)
                } else if let completion {
                    lock.unlock()
                    switch completion {
                    case .success:
                        continuation.resume(returning: nil)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                } else if cancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                } else {
                    chunkWaiter = continuation
                    lock.unlock()
                }
            }
        } onCancel: {
            cancel()
        }
    }

    /// Cancels the transport task and unblocks any pending consumer. Used
    /// by the response's cancel handle (central tracking) and by consumer
    /// task cancellation.
    func cancel() {
        lock.lock()
        guard !cancelled else {
            lock.unlock()
            return
        }
        cancelled = true
        let task = self.task
        let waiter = chunkWaiter
        chunkWaiter = nil
        lock.unlock()

        task?.cancel()
        waiter?.resume(throwing: CancellationError())
    }

    private func drainedBelowLowWaterLocked() -> Bool {
        guard suspendedForBackpressure, bufferedBytes <= lowWaterMark else {
            return false
        }

        suspendedForBackpressure = false
        return true
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let http = response as? HTTPURLResponse
        let statusCode = http?.statusCode
        let headers: [String: String]? = http.map { httpResponse in
            var mapped: [String: String] = [:]
            for (key, value) in httpResponse.allHeaderFields {
                if let key = key as? String, let value = value as? String {
                    mapped[key] = value
                }
            }
            return mapped
        }

        lock.lock()
        switch headState {
        case .waiting(let continuation):
            headState = .delivered
            lock.unlock()
            continuation.resume(returning: (statusCode, headers))
        default:
            headState = .received(statusCode: statusCode, headers: headers)
            lock.unlock()
        }

        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Transport-arrival boundaries are preserved; only oversized
        // callbacks are split (decision 2).
        var pieces: [Data] = []
        var index = data.startIndex
        while index < data.endIndex {
            let end = data.index(index, offsetBy: Self.maxChunkLength, limitedBy: data.endIndex) ?? data.endIndex
            pieces.append(Data(data[index..<end]))
            index = end
        }

        lock.lock()
        if let waiter = chunkWaiter, buffer.isEmpty, let first = pieces.first {
            chunkWaiter = nil
            for piece in pieces.dropFirst() {
                buffer.append(piece)
                bufferedBytes += piece.count
            }
            let suspendTask = crossedHighWaterLocked()
            let task = self.task
            lock.unlock()
            waiter.resume(returning: first)
            if suspendTask, let task {
                suspendHook(task)
            }
            return
        }

        for piece in pieces {
            buffer.append(piece)
            bufferedBytes += piece.count
        }
        let suspendTask = crossedHighWaterLocked()
        let task = self.task
        lock.unlock()
        if suspendTask, let task {
            suspendHook(task)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.lock()
        completion = error.map { .failure($0) } ?? .success(())

        var headContinuation: CheckedContinuation<(statusCode: Int?, headers: [String: String]?), any Error>?
        if case .waiting(let continuation) = headState {
            headState = .delivered
            headContinuation = continuation
        } else if case .pending = headState, let error {
            headState = .failed(error)
        }

        let waiter = chunkWaiter
        chunkWaiter = nil
        let session = companionSession
        companionSession = nil
        lock.unlock()

        if let headContinuation {
            // The error beat the head (connection refused): stream() throws.
            headContinuation.resume(throwing: error ?? PapyrusError("The stream completed before a response head arrived."))
        }

        if let waiter {
            if let error {
                waiter.resume(throwing: error)
            } else {
                waiter.resume(returning: nil)
            }
        }

        session?.finishTasksAndInvalidate()
    }

    private func crossedHighWaterLocked() -> Bool {
        guard !suspendedForBackpressure, bufferedBytes >= highWaterMark else {
            return false
        }

        suspendedForBackpressure = true
        return true
    }
}
