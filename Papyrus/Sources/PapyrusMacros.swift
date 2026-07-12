import Foundation

// MARK: Protocol attributes

@attached(peer, names: suffixed(API))
public macro API() = #externalMacro(module: "PapyrusPlugin", type: "APIMacro")

@attached(extension, names: named(registerHandlers))
@attached(peer, names: suffixed(Live), suffixed(Routes))
public macro Routes() = #externalMacro(module: "PapyrusPlugin", type: "RoutesMacro")

@attached(peer, names: suffixed(Mock))
public macro Mock() = #externalMacro(module: "PapyrusPlugin", type: "MockMacro")

/// Generates a protocol extension with default-argument wrappers (F-09,
/// upstream #31/#45): every endpoint with optional parameters gains an
/// overload defaulting them to `nil` (see `@Default` for custom values).
/// The extension serves every conformer — generated `…API` structs and
/// `…Mock` classes alike. Protocol-level only.
@attached(extension, names: arbitrary)
public macro Defaults() = #externalMacro(module: "PapyrusPlugin", type: "DefaultsMacro")

/// Function-level marker consumed by `@Defaults`: maps parameter names to
/// default-value expressions, e.g. `@Default(["limit": 20])`. A dictionary
/// literal is the only spelling Swift's macro declarations allow for
/// arbitrary labels; keys must be plain string literals naming the
/// parameter's internal name, values are preserved as source text
/// (`["mode": Config.slow]` works) and type-checked when the generated
/// extension compiles — a mismatch is reported against the `@Defaults`
/// expansion buffer, not this marker line; trace it back via the parameter
/// name in the message. On optional parameters the marker value replaces
/// the automatic `nil`. Without `@Defaults` on the protocol the marker is
/// inert.
@attached(peer)
public macro Default(_ values: [String: Any]) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

// MARK: Protocol or Function attributes

@attached(peer)
public macro Headers(_ headers: [String: String]) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro KeyMapping(_ mapping: KeyMapping) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro Authorization(_ value: RequestBuilder.AuthorizationHeader) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro JSON(encoder: JSONEncoder = JSONEncoder(), decoder: JSONDecoder = JSONDecoder()) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro URLForm(_ encoder: URLEncodedFormEncoder = URLEncodedFormEncoder()) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro Multipart(_ encoder: MultipartEncoder = MultipartEncoder()) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro Coder(encoder: any HTTPBodyEncoder, decoder: any HTTPBodyDecoder) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

/// Sets the request timeout in seconds (F-07). Protocol-level applies to
/// every endpoint; a function-level attribute overrides it. For
/// URLSession-backed requests this is `URLRequest.timeoutInterval` —
/// URLSession's *idle* timeout (time between received data), not a
/// whole-request limit like OkHttp's callTimeout; use
/// `URLSessionConfiguration.timeoutIntervalForResource` or Task
/// cancellation for that. Custom request types that don't implement
/// `PapyrusRequest.timeout` ignore it silently.
@attached(peer)
public macro Timeout(_ seconds: TimeInterval) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

/// Decodes non-2xx response bodies as `type` and throws
/// ``TypedHTTPError`` carrying the decoded payload (F-02). Protocol-level
/// applies to every endpoint; a function-level attribute overrides it.
/// Has no effect on endpoints returning `PapyrusResponse` (they skip
/// validation) — call `validate(errorType:using:)` yourself there.
@attached(peer)
public macro ErrorBody<E: Decodable & Sendable>(_ type: E.Type) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

// MARK: Function attributes

@attached(peer)
public macro HTTP(_ path: String, method: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro DELETE(_ path: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro GET(_ path: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro PATCH(_ path: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro POST(_ path: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro PUT(_ path: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro OPTIONS(_ path: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro HEAD(_ path: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro TRACE(_ path: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro CONNECT(_ path: String) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

// Path-less overloads for endpoints whose URL is provided at call time by
// a `Url<T>` parameter (F-01 dynamic URLs). `@HTTP` has no path-less form —
// its `method` argument is required.

@attached(peer)
public macro DELETE() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro GET() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro PATCH() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro POST() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro PUT() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro OPTIONS() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro HEAD() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro TRACE() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

@attached(peer)
public macro CONNECT() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

// MARK: Parameter attributes

/*

 Macros are no longer allowed on function parameters. We'll have to use the
 typealiases below until they are again.

 https://forums.swift.org/t/accessor-macro-cannot-be-attached-to-a-parameter/66669/6

 @attached(accessor)
 public macro Header(_ key: String? = nil) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

 @attached(accessor)
 public macro Query(_ key: String? = nil) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

 @attached(accessor)
 public macro Path(_ key: String? = nil) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

 @attached(accessor)
 public macro Field(_ key: String? = nil) = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

 @attached(accessor)
 public macro Body() = #externalMacro(module: "PapyrusPlugin", type: "DecoratorMacro")

 */

public typealias Path<T> = T
public typealias Header<T> = T
public typealias Query<T> = T
public typealias Field<T> = T
public typealias Body<T> = T
/// A parameter holding query items whose keys are only known at call time
/// (Retrofit's `@QueryMap`, F-04). Keys are sent verbatim — `KeyMapping`
/// does not apply — and values are percent-encoded as usual; a nil value
/// skips its key. Dictionary order is not preserved. Repeated keys
/// (`[String: [T]]` fan-out) are not supported.
public typealias QueryMap<Value: Encodable> = [String: Value]
/// `QueryMap`'s body-field counterpart (Retrofit's `@FieldMap`, F-04).
/// Same rules; mutually exclusive with `Body`. Under `@Multipart` the
/// values follow the mixed-field conversion rules (upstream #62).
public typealias FieldMap<Value: Encodable> = [String: Value]
/// Headers whose names are only known at call time (Retrofit's
/// `@HeaderMap`, F-04). Names are sent verbatim (no Http-Header-Case
/// conversion); a user-supplied Content-Type/Content-Length here wins over
/// the generated ones, like any explicit header.
public typealias HeaderMap = [String: String]
/// Marks a parameter as the request's dynamic URL (Retrofit's `@Url`):
/// the value replaces the endpoint's URL at call time, resolved against
/// the provider's `baseURL` with browser-link semantics (F-01). Supported
/// wrapped types: `String` and `Foundation.URL`; the endpoint must use a
/// path-less method attribute (`@GET`) and no `Path` parameters.
public typealias Url<T> = T
