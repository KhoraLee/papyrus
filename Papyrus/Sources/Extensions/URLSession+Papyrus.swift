import Foundation
import HTTPTypes
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension Provider {
    public convenience init(baseURL: String,
                            urlSession: URLSession = .shared,
                            modifiers: [any RequestModifier] = [],
                            interceptors: [any Interceptor] = []) {
        self.init(baseURL: baseURL, http: urlSession, modifiers: modifiers, interceptors: interceptors)
    }
}

// MARK: `HTTPService` Conformance

extension URLSession: HTTPService {
    public func build(method: String, url: URL, headers: HTTPFields, body: Data?) -> any PapyrusRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.headers = headers
        return request
    }

    public func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        guard let urlRequest = req.urlRequest ?? req.makeURLRequest() else {
            let error = PapyrusError("Unable to create a URLRequest from \(req); it has no url.")
            return _Response(request: nil, response: nil, error: error, body: nil)
        }

#if canImport(FoundationNetworking) // corelibs-foundation platforms don't have access to async URLSession APIs
        return await withCheckedContinuation { continuation in
            dataTask(with: urlRequest) { data, response, error in
                let response = _Response(request: urlRequest, response: response, error: error, body: data)
                continuation.resume(returning: response)
            }.resume()
        }
#else
        do {
            let (data, res) = try await data(for: urlRequest)
            return _Response(request: urlRequest, response: res, error: nil, body: data)
        } catch {
            return _Response(request: urlRequest, response: nil, error: error, body: nil)
        }
#endif
    }
}

// MARK: `Response` Conformance

extension PapyrusResponse {
    /// The underlying `URLRequest`, if this response came from a
    /// `URLSession` backed service. `nil` otherwise.
    public var urlRequest: URLRequest? { (self as? _Response)?.urlRequest ?? nil }
    /// The underlying `URLResponse`, if this response came from a
    /// `URLSession` backed service. `nil` otherwise.
    public var urlResponse: URLResponse? { (self as? _Response)?.urlResponse }
}

private struct _Response: PapyrusResponse {
    let urlRequest: URLRequest?
    let urlResponse: URLResponse?

    var request: (any PapyrusRequest)? { urlRequest }
    let error: (any Error)?
    let body: Data?
    let headers: HTTPFields?
    var statusCode: Int? { (urlResponse as? HTTPURLResponse)?.statusCode }

    init(request: URLRequest?, response: URLResponse?, error: (any Error)?, body: Data?) {
        self.urlRequest = request
        self.urlResponse = response
        self.error = error
        self.body = body
        self.headers = (response as? HTTPURLResponse)?.papyrusHeaderFields
    }
}

extension HTTPURLResponse {
    /// Field-level bridge from `allHeaderFields`. Pairs whose name is not a
    /// valid RFC 9110 token are skipped — the same tolerance the previous
    /// dictionary bridge applied to non-String pairs. Note Foundation has
    /// already coalesced duplicate names at this point, and dictionary
    /// iteration order is not meaningful, so field order is unspecified.
    var papyrusHeaderFields: HTTPFields {
        var fields = HTTPFields()
        for (key, value) in allHeaderFields {
            guard let key = key as? String,
                  let value = value as? String,
                  let name = HTTPField.Name(key) else { continue }
            fields.append(HTTPField(name: name, value: value))
        }
        return fields
    }
}

// MARK: `Request` Conformance

extension PapyrusRequest {
    /// `self`, if this request is backed by a `URLRequest`. `nil` otherwise.
    public var urlRequest: URLRequest? {
        self as? URLRequest
    }

    /// Builds an equivalent `URLRequest` from this request's components.
    /// `nil` if the request has no url.
    func makeURLRequest() -> URLRequest? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.headers = headers
        return request
    }
}

extension URLRequest: PapyrusRequest {
    public var body: Data? {
        get { httpBody }
        set { httpBody = newValue }
    }

    public var method: String {
        get { httpMethod ?? "" }
        set { httpMethod = newValue }
    }

    public var headers: HTTPFields {
        get {
            var fields = HTTPFields()
            for (key, value) in allHTTPHeaderFields ?? [:] {
                guard let name = HTTPField.Name(key) else { continue }
                fields.append(HTTPField(name: name, value: value))
            }
            return fields
        }
        set {
            allHTTPHeaderFields = nil
            var seenNames = Set<String>()
            for field in newValue {
                guard seenNames.insert(field.name.canonicalName).inserted else { continue }
                // One URLRequest header per name, joined by the HTTPFields
                // subscript so the separator is name-appropriate: "; " for
                // Cookie (RFC 6265 — HTTPFields stores cookies as split
                // fields), ", " for everything else. A naive per-field
                // addValue would comma-join cookies.
                setValue(newValue[field.name], forHTTPHeaderField: field.name.rawName)
            }
        }
    }

    /// Bridges to `timeoutInterval`. Note URLSession's semantics: this is
    /// an *idle* timeout (time between received data), not a whole-request
    /// limit like OkHttp's callTimeout — use
    /// `URLSessionConfiguration.timeoutIntervalForResource` or Task
    /// cancellation for that. The getter returns `timeoutInterval` as-is,
    /// including the 60-second default ("unset" and "set to 60" are
    /// indistinguishable); assigning nil is a no-op rather than a reset to
    /// the default (F-07 decision 1).
    public var timeout: TimeInterval? {
        get { timeoutInterval }
        set {
            if let newValue {
                timeoutInterval = newValue
            }
        }
    }
}
