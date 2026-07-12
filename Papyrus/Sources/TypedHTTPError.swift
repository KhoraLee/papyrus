import Foundation

/// The error thrown by ``PapyrusResponse/validate(errorType:using:)`` when a
/// non-2xx response body decodes as `Payload` (F-02, Retrofit's
/// `errorBody()` made typed):
///
/// ```swift
/// do { _ = try await api.user(id: 1) }
/// catch let error as TypedHTTPError<APIErrorPayload> {
///     print(error.payload.message, error.statusCode ?? -1)
/// }
/// ```
public struct TypedHTTPError<Payload: Decodable & Sendable>: Error, LocalizedError, Sendable {
    /// The error body, decoded as the endpoint's `@ErrorBody` type.
    public let payload: Payload
    /// The failing response, for status/header/raw-body inspection.
    public let response: any PapyrusResponse

    public var statusCode: Int? { response.statusCode }

    public var errorDescription: String? {
        "Unsuccessful status code: \(statusCode.map(String.init) ?? "nil"). Decoded \(Payload.self)."
    }

    public init(payload: Payload, response: any PapyrusResponse) {
        self.payload = payload
        self.response = response
    }
}

extension PapyrusResponse {
    /// ``validate()`` with a typed error body: the success judgment is
    /// identical (transport errors rethrown first, then the 2xx check with
    /// m10's "nil status passes"), but when the status check fails and the
    /// body decodes as `errorType`, a ``TypedHTTPError`` carrying the
    /// decoded payload is thrown instead of a plain `PapyrusError`.
    ///
    /// If the body is missing or does not decode (e.g. the server returned
    /// an HTML error page), this falls back to exactly what ``validate()``
    /// throws — the original HTTP error is never masked by a
    /// `DecodingError`. Use ``decodeError(_:using:)`` when you want the
    /// decoding failure surfaced instead.
    @discardableResult
    public func validate<E: Decodable & Sendable>(
        errorType: E.Type,
        using decoder: any HTTPBodyDecoder
    ) throws -> Self {
        // Transport errors win — no body decoding is attempted.
        if let error { throw error }

        // `try?`: a throwing body (a streaming head) means "nothing
        // buffered to decode" — it falls through to validate() below, so
        // the HTTP error is never masked (the same rule as a non-decoding
        // body).
        if let statusCode, !(200..<300).contains(statusCode),
           let body = try? body, !body.isEmpty,
           let payload = try? decoder.decode(E.self, from: body) {
            throw TypedHTTPError(payload: payload, response: self)
        }

        // Success, or fallback: defer to validate() so the thrown error is
        // exactly the untyped one.
        return try validate()
    }

    /// Manual counterpart used without the macro: decodes this response's
    /// body as `type` regardless of status code. Unlike
    /// ``validate(errorType:using:)`` there is no fallback — a decoding
    /// failure throws the `DecodingError` as-is, and a nil/empty body
    /// throws a `PapyrusError`.
    public func decodeError<E: Decodable & Sendable>(
        _ type: E.Type = E.self,
        using decoder: any HTTPBodyDecoder
    ) throws -> E {
        // No fallback here by contract — a throwing body (streaming head)
        // propagates as-is.
        guard let body = try body, !body.isEmpty else {
            throw PapyrusError("Unable to decode error `\(E.self)` from a `Response`; the response body was nil or empty.", request, self)
        }

        return try decoder.decode(type, from: body)
    }
}
