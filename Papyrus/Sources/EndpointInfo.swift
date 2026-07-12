/// Static metadata of the endpoint that originated a request (F-08,
/// Retrofit's `Invocation` tag): which service, function, method, and
/// path template — the substrate for per-endpoint logging, metrics, and
/// retry conditions.
public struct EndpointInfo: Sendable, Hashable {
    /// The `@API` protocol's name (e.g. `"Todos"`).
    public let apiName: String
    /// The endpoint function's bare name (e.g. `"todos"`) — overloads are
    /// not distinguished (MC-M1's known limit, accepted for v1).
    public let functionName: String
    /// The HTTP method (e.g. `"GET"`).
    public let method: String
    /// The path as written on the attribute, before parameter substitution
    /// (e.g. `"/todos/:id"`).
    public let pathTemplate: String

    public init(apiName: String, functionName: String, method: String, pathTemplate: String) {
        self.apiName = apiName
        self.functionName = functionName
        self.method = method
        self.pathTemplate = pathTemplate
    }
}

public enum PapyrusContext {
    /// The endpoint of the Papyrus request executing in the current Task.
    /// Non-nil only inside `Provider.request`'s interceptor chain and
    /// `HTTPService` call; requests built manually (without the macro)
    /// leave it nil. `RequestModifier`s should read `builder.endpoint`
    /// directly instead — they receive the builder before this binding.
    /// Standard TaskLocal semantics apply: inherited by `Task {}` and
    /// child tasks, NOT by `Task.detached`.
    @TaskLocal public static var endpoint: EndpointInfo?
}
