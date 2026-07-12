import Foundation

/// Makes URL requests.
public final class Provider: Sendable {
    public let baseURL: String
    public let http: any HTTPService
    public let provider: any CoderProvider
    private let interceptors: ResourceMutex<[any Interceptor]>
    private let modifiers: ResourceMutex<[any RequestModifier]>

    public init(
        baseURL: String,
        http: any HTTPService,
        modifiers: [any RequestModifier] = [],
        interceptors: [any Interceptor] = [],
        provider: any CoderProvider = DefaultProvider()
    ) {
        self.baseURL = baseURL
        self.http = http
        self.provider = provider
        self.interceptors = .init(resource: interceptors)
        self.modifiers = .init(resource: modifiers)
    }

    public func newBuilder(method: String, path: String) -> RequestBuilder {
        RequestBuilder(baseURL: baseURL, method: method, path: path, provider: provider)
    }

    public func add(interceptor: any Interceptor) {
        interceptors.withLock { resource in
            resource.append(interceptor)
        }
    }

    public func insert(interceptor: any Interceptor, at index: Int) {
        interceptors.withLock { resource in
            resource.insert(interceptor, at: index)
        }
    }

    public func modifyRequests(action: @Sendable @escaping (inout RequestBuilder) throws -> Void) -> Self {
        struct AnonymousModifier: RequestModifier {
            let action: @Sendable (inout RequestBuilder) throws -> Void

            func modify(req: inout RequestBuilder) throws {
                try action(&req)
            }
        }

        modifiers.withLock { resource in
            resource.append(AnonymousModifier(action: action))
        }
        return self
    }

    @discardableResult
    public func intercept(action: @Sendable @escaping (
        any PapyrusRequest,
        (any PapyrusRequest) async throws -> any PapyrusResponse
    ) async throws -> any PapyrusResponse) -> Self {
        struct AnonymousInterceptor: Interceptor {
            let action: @Sendable (any PapyrusRequest, Interceptor.Next) async throws -> any PapyrusResponse

            func intercept(req: any PapyrusRequest,
                           next: Interceptor.Next) async throws -> any PapyrusResponse {
                try await action(req, next)
            }
        }
        interceptors.withLock { resource in
            resource.append(AnonymousInterceptor(action: action))
        }
        return self
    }

    @discardableResult
    public func request(_ builder: inout RequestBuilder) async throws -> any PapyrusResponse {
        let request = try createRequest(&builder)
        let chain = interceptorChain(innermost: http.request)

        // F-08: the endpoint metadata rides a TaskLocal across the
        // interceptor chain and the HTTPService call. Modifiers ran before
        // this point and read builder.endpoint directly.
        return try await PapyrusContext.$endpoint.withValue(builder.endpoint) {
            try await chain(request)
        }
    }

    /// Executes the request expecting a streamed body (F-03). The
    /// configured service must adopt ``StreamingHTTPService``; the
    /// response travels the same interceptor chain as `request(_:)`
    /// (head-only — see ``StreamingResponse``), and this method centrally
    /// tracks every stream the chain creates: abandoned ones (a retry's
    /// first attempt, say) are deterministically cancelled, a buffered
    /// substitution (`body != nil`, e.g. a cache hit) is downgraded to a
    /// single-chunk stream, and a substitution that LOSES a created stream
    /// throws — loudly, in release too, because that is the one case where
    /// data actually disappears.
    public func stream(_ builder: inout RequestBuilder) async throws -> StreamingResponse {
        let request = try createRequest(&builder)
        guard let streaming = http as? any StreamingHTTPService else {
            throw PapyrusError("The configured HTTPService (\(type(of: http))) does not support streaming; adopt StreamingHTTPService to enable it.")
        }

        let tracker = StreamTracker()
        let chain = interceptorChain(innermost: { req in
            let response = try await streaming.stream(req)
            tracker.record(response)
            return response
        })

        let endpoint = builder.endpoint
        let returned: any PapyrusResponse
        do {
            returned = try await PapyrusContext.$endpoint.withValue(endpoint) {
                try await chain(request)
            }
        } catch {
            // The chain threw past a created stream — clean up transport.
            tracker.cancelAll(except: nil)
            throw error
        }

        return try tracker.resolve(returned)
    }

    /// The interceptor chain folded over `innermost` (first registered =
    /// outermost) — shared by `request(_:)` and `stream(_:)`.
    private func interceptorChain(
        innermost: @escaping @Sendable (any PapyrusRequest) async throws -> any PapyrusResponse
    ) -> @Sendable (any PapyrusRequest) async throws -> any PapyrusResponse {
        var next = innermost
        interceptors.withLock { resource in
            for interceptor in resource.reversed() {
                let _next = next
                next = { try await interceptor.intercept(req: $0, next: _next) }
            }
        }

        return next
    }

    private func createRequest(_ builder: inout RequestBuilder) throws -> any PapyrusRequest {
        // Snapshot the modifiers under the lock, then run user code outside
        // it. `modify` is user code and may call back into this provider
        // (e.g. `modifyRequests`); running it while holding the non-recursive
        // lock would deadlock. Same pattern as the interceptor chain: a
        // modifier registered during another modifier's execution takes
        // effect starting with the next request.
        let modifiers = modifiers.withLock { $0 }
        for modifier in modifiers {
            try modifier.modify(req: &builder)
        }

        let url = try builder.fullURL()
        let (body, headers) = try builder.bodyAndHeaders()
        var request = http.build(method: builder.method, url: url, headers: headers, body: body)
        if let timeout = builder.timeout {
            // Dispatches to the conformer's witness because `timeout` is a
            // protocol requirement (F-07); types that don't implement it
            // get the no-op default and ignore the value silently.
            request.timeout = timeout
        }

        return request
    }
}

public protocol Interceptor: Sendable {
    typealias Next = @Sendable (any PapyrusRequest) async throws -> any PapyrusResponse
    func intercept(req: any PapyrusRequest, next: Next) async throws -> any PapyrusResponse
}

public protocol RequestModifier: Sendable {
    func modify(req: inout RequestBuilder) throws
}
