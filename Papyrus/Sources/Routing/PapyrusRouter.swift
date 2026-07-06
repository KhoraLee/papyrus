public protocol PapyrusRouter {
    func register(
        method: String,
        path: String,
        action: @Sendable @escaping (RouterRequest) async throws -> RouterResponse
    )
}
