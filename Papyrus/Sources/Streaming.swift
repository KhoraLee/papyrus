import Foundation
import HTTPTypes

/// A response whose head has arrived while the body is still in flight
/// (F-03, upstream #44 — large downloads and SSE/LLM streams).
///
/// ```swift
/// let res = try await api.download(id: "abc")
/// try res.validate()                       // head-based (statusCode)
/// for try await chunk in res.chunks { … }  // or `res.lines` for SSE/JSONL
/// ```
///
/// Note that non-2xx heads return normally — `validate()` decides — and
/// the ERROR body is streamable too (unlike Retrofit, which always buffers
/// error bodies; here the caller chooses).
public struct StreamingResponse: Sendable {
    public let statusCode: Int?
    /// The head's header fields (`HTTPFields` — lookups are
    /// case-insensitive, duplicate names preserved), or nil when the
    /// transport supplied none.
    public let headers: HTTPFields?
    /// The body, chunk by chunk, at transport-arrival boundaries (no
    /// batching delay — decision 2). Single-consumption (one-shot), like
    /// Retrofit's ResponseBody: a second iteration ends immediately.
    public let chunks: AsyncThrowingStream<Data, any Error>

    /// Cancels the underlying transport task, when there is one (the
    /// URLSession path injects it). Used by `Provider.stream`'s central
    /// tracking to deterministically cancel abandoned streams.
    let cancelHandle: (@Sendable () -> Void)?
    /// Identity token shared by ``replacing(chunks:)`` rebuilds: marker
    /// identity is how the central tracker tells "the same stream,
    /// wrapped" from a substitution.
    let chainMarker: ChainMarker

    public init(statusCode: Int?, headers: HTTPFields?, chunks: AsyncThrowingStream<Data, any Error>) {
        self.init(statusCode: statusCode, headers: headers, chunks: chunks, cancel: nil)
    }

    init(
        statusCode: Int?,
        headers: HTTPFields?,
        chunks: AsyncThrowingStream<Data, any Error>,
        cancel: (@Sendable () -> Void)?,
        marker: ChainMarker = ChainMarker()
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.chunks = chunks
        self.cancelHandle = cancel
        self.chainMarker = marker
    }

    /// Rebuilds this response with transformed chunks while preserving the
    /// transport linkage — the cancel handle and the central tracker's
    /// identity. This is THE form for interceptors that wrap a stream
    /// (progress, metrics):
    ///
    /// ```swift
    /// guard let streaming = res as? StreamingResponse else { return res }
    /// return streaming.replacing(chunks: counted(streaming.chunks))
    /// ```
    ///
    /// A hand-built `StreamingResponse(statusCode:headers:chunks:)` would
    /// instead look like a substitution to `Provider.stream`, and the
    /// ORIGINAL transport would be cancelled as abandoned — killing the
    /// wrapped stream.
    public func replacing(chunks newChunks: AsyncThrowingStream<Data, any Error>) -> StreamingResponse {
        StreamingResponse(
            statusCode: statusCode,
            headers: headers,
            chunks: newChunks,
            cancel: cancelHandle,
            marker: chainMarker
        )
    }

    /// The `Content-Length` header, if present — for progress math against
    /// consumed bytes.
    public var expectedContentLength: Int64? {
        headers?[.contentLength].flatMap(Int64.init)
    }

    /// Newline-separated lines (SSE, JSONL): built on `chunks`, so use one
    /// or the other. CRLF is normalized (`\r` stripped); a final
    /// unterminated line is emitted when the stream ends.
    public var lines: AsyncThrowingStream<String, any Error> {
        let chunks = self.chunks
        return AsyncThrowingStream { continuation in
            let task = Task {
                func emit(_ lineData: Data) {
                    var line = lineData
                    if line.last == 0x0D { // \r
                        line = line.dropLast()
                    }
                    continuation.yield(String(decoding: line, as: UTF8.self))
                }

                var buffer = Data()
                do {
                    for try await chunk in chunks {
                        buffer.append(chunk)
                        while let newline = buffer.firstIndex(of: 0x0A) { // \n
                            emit(buffer.prefix(upTo: newline))
                            buffer = Data(buffer.suffix(from: buffer.index(after: newline)))
                        }
                    }

                    if !buffer.isEmpty {
                        emit(buffer)
                    }

                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Test convenience (decision 5): a response whose stream emits the
    /// given chunks immediately and finishes — for hand-built mocks.
    public static func mock(
        statusCode: Int = 200,
        headers: HTTPFields? = nil,
        chunks chunkList: [Data]
    ) -> StreamingResponse {
        StreamingResponse(
            statusCode: statusCode,
            headers: headers,
            chunks: AsyncThrowingStream { continuation in
                for chunk in chunkList {
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
        )
    }

    /// Pure identity token (a class so every copy of the struct shares
    /// it) — `StreamTracker` matches streams by marker identity.
    final class ChainMarker: Sendable {}
}

/// Head-only `PapyrusResponse` conformance so streaming responses travel
/// the EXISTING interceptor chain (decision 1 — the OkHttp shape: head +
/// lazy body). Head-based interceptors — header injection, retry on
/// status, auth refresh, curl logging — just work; `validate()` comes from
/// the standard extension and judges the head (m10 rules included).
/// Interceptors that want the stream downcast: `res as? StreamingResponse`
/// and wrap `chunks` via ``StreamingResponse/replacing(chunks:)`` (progress/
/// metrics — that form preserves the transport linkage; a hand-built
/// response would be cancelled as abandoned). Full-body observation and
/// streaming are fundamentally at odds (OkHttp documents the same) —
/// buffering is the user's explicit choice.
extension StreamingResponse: PapyrusResponse {
    public var request: (any PapyrusRequest)? { nil }
    /// Always nil: the head arriving IS transport success. Note for retry
    /// conditions: only status-based branches can fire on streaming heads.
    public var error: (any Error)? { nil }
    /// Always throws — there is no buffered body; it arrives via
    /// ``chunks``. `get throws` (1.0) removed the head-only lie this
    /// property used to tell with nil + a debug-only assertion.
    /// `validate(errorType:)` treats the throw as "nothing buffered" and
    /// falls back to the untyped error; `decode`/`decodeError` propagate
    /// it.
    public var body: Data? {
        get throws {
            throw PapyrusError("StreamingResponse has no buffered body — the body arrives via `chunks`; cast the response to StreamingResponse instead.")
        }
    }
}

/// An `HTTPService` that can stream response bodies. `Provider.stream`
/// requires the configured service to adopt this; conformers return as
/// soon as the head arrives.
public protocol StreamingHTTPService: HTTPService {
    func stream(_ req: any PapyrusRequest) async throws -> StreamingResponse
}

/// `Provider.stream`'s central bookkeeping (F-03 decision 1): every
/// stream the innermost service creates is recorded here, and after the
/// chain returns exactly one outcome is resolved. Ports OkHttp's
/// forced-close discipline — existing interceptors can't be
/// retroactively taught a close contract, so the party holding both ends
/// of the chain cleans up.
final class StreamTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var created: [StreamingResponse] = []

    /// Records a chain-created stream.
    func record(_ response: StreamingResponse) {
        lock.lock()
        created.append(response)
        lock.unlock()
    }

    /// Cancels every created stream except `kept` (matched by marker
    /// identity — struct copies share their marker).
    func cancelAll(except kept: StreamingResponse?) {
        lock.lock()
        let toCancel = created.filter { $0.chainMarker !== kept?.chainMarker }
        lock.unlock()
        for abandoned in toCancel {
            abandoned.cancelHandle?()
        }
    }

    /// Substitution judgment after the chain returns — see
    /// `Provider.stream`'s doc comment for the three cases.
    func resolve(_ returned: any PapyrusResponse) throws -> StreamingResponse {
        if let streaming = returned as? StreamingResponse {
            cancelAll(except: streaming)
            return streaming
        }

        // A custom substituted response whose `body` getter throws aborts
        // the call with that error (streaming heads can't reach here — the
        // cast above catches every StreamingResponse).
        if let body = try returned.body {
            // Buffered substitution (cache hit and friends): a defined
            // downgrade to a single-chunk stream.
            cancelAll(except: nil)
            return StreamingResponse(
                statusCode: returned.statusCode,
                headers: returned.headers,
                chunks: AsyncThrowingStream { continuation in
                    continuation.yield(body)
                    continuation.finish()
                }
            )
        }

        lock.lock()
        let lostStreams = !created.isEmpty
        lock.unlock()
        guard !lostStreams else {
            // A stream was created but neither returned nor buffered —
            // the data is gone. Loud in release too.
            cancelAll(except: nil)
            throw PapyrusError("An interceptor replaced a StreamingResponse with a body-less response, losing the stream. Return the StreamingResponse itself (wrapping its `chunks` is fine) or a buffered response with a body.")
        }

        // No stream was ever created (the chain short-circuited with a
        // body-less response): an already-finished, empty stream.
        return StreamingResponse(
            statusCode: returned.statusCode,
            headers: returned.headers,
            chunks: AsyncThrowingStream { $0.finish() }
        )
    }
}
