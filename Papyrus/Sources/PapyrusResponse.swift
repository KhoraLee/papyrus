import Foundation
import HTTPTypes

public protocol PapyrusResponse: Sendable {
    var request: (any PapyrusRequest)? { get }
    /// The buffered response body. Effectful (SE-0310) so conformers that
    /// have no buffered body — ``StreamingResponse``, whose body arrives
    /// via `chunks` — can throw instead of lying with nil. Buffered
    /// conformers satisfy this with a plain stored property.
    var body: Data? { get throws }
    /// The response's header fields, or nil if no HTTP response was received
    /// (e.g. a transport error). `HTTPFields` lookups are case-insensitive
    /// by construction and duplicate names (`Set-Cookie`) are preserved.
    var headers: HTTPFields? { get }
    var statusCode: Int? { get }
    var error: (any Error)? { get }
}

extension PapyrusResponse {
    /// Case-insensitive header lookup — 0.x stopgap kept for migration.
    /// `HTTPFields` lookups are case-insensitive natively; use
    /// `headers?[HTTPField.Name("...")!]` or a static name like
    /// `headers?[.contentType]` instead.
    @available(*, deprecated, message: "Use headers?[HTTPField.Name] — HTTPFields lookups are case-insensitive.")
    public subscript(header name: String) -> String? {
        HTTPField.Name(name).flatMap { headers?[$0] }
    }

    /// Validates the status code of a Response, as well as any transport errors that may have occurred.
    ///
    /// A `nil` status code passes validation: test doubles and custom
    /// services without HTTP status information would otherwise never
    /// validate, so "undecidable means pass" is the deliberate convention
    /// (audit m10). Transport errors are checked first and rethrown as-is.
    @discardableResult
    public func validate() throws -> Self {
        if let error { throw error }
        if let statusCode, !(200..<300).contains(statusCode) { throw makePapyrusError(with: "Unsuccessful status code: \(statusCode).") }
        return self
    }
    
    /// Returns the raw response body after validating the response.
    ///
    /// The `decoder` parameter is intentionally unused: `Data` return types
    /// mean "give me the raw bytes", and generated code for `-> Data`
    /// endpoints relies on this. Note the asymmetry with the `Decodable`
    /// overloads, which use the decoder but do **not** validate (audit m4 —
    /// pinned contract).
    public func decode(_ type: Data?.Type = Data?.self, using decoder: any HTTPBodyDecoder) throws -> Data? {
        try validate().body
    }
    
    /// Non-optional variant of the raw-body overload above: delegates to it
    /// (so it also validates and ignores the decoder — pinned contract,
    /// audit m4) and throws if the body is nil.
    public func decode(_ type: Data.Type = Data.self, using decoder: any HTTPBodyDecoder) throws -> Data {
        guard let body = try decode(Data?.self, using: decoder) else {
            throw makePapyrusError(with: "Unable to return the body of a `Response`; the body was nil.")
        }
        
        return body
    }
    
    /// Decodes the response body with the given decoder, returning `nil` for
    /// a nil or empty body.
    ///
    /// Does **not** validate the response — call ``validate()`` first if you
    /// need status-code/transport-error checking (generated endpoint code
    /// already does). This is the mirror image of the `Data` overloads,
    /// which validate but return raw bytes (audit m4 — pinned contract).
    public func decode<D: Decodable>(_ type: D?.Type = D?.self, using decoder: any HTTPBodyDecoder) throws -> D? {
        guard let body = try body, !body.isEmpty else {
            return nil
        }

        return try decoder.decode(type, from: body)
    }
    
    /// Non-optional variant: uses the decoder but does **not** validate
    /// (audit m4 — pinned contract), and fails before consulting the decoder
    /// when the body is nil or empty (audit m18) — custom decoders that
    /// tolerate empty input are intentionally not reached; use the optional
    /// overload for empty-body endpoints.
    public func decode<D: Decodable>(_ type: D.Type = D.self, using decoder: any HTTPBodyDecoder) throws -> D {
        guard let body = try body else {
            throw makePapyrusError(with: "Unable to decode `\(D.self)` from a `Response`; body was nil.")
        }

        guard !body.isEmpty else {
            throw makePapyrusError(with: "Unable to decode `\(D.self)` from a `Response`; the response body was empty. Use an optional return type (`\(D.self)?`) if an empty body is expected.")
        }

        return try decoder.decode(type, from: body)
    }
    
    private func makePapyrusError(with message: String) -> PapyrusError {
        PapyrusError(message, request, self)
    }
}

extension PapyrusResponse where Self == ErrorResponse {
    public static func error(_ error: any Error) -> any PapyrusResponse {
        ErrorResponse(error)
    }
}

public struct ErrorResponse: PapyrusResponse {
    let _error: (any Error)?

    public init(_ error: any Error) {
        self._error = error
    }

    public var request: (any PapyrusRequest)? { nil }
    public var body: Data? { nil }
    public var headers: HTTPFields? { nil }
    public var statusCode: Int? { nil }
    public var error: (any Error)? { _error }
}
