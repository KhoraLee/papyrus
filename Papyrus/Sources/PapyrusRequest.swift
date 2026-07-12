import Foundation
import HTTPTypes

public protocol PapyrusRequest: Sendable {
    var url: URL? { get set }
    var method: String { get set }
    var headers: HTTPFields { get set }
    var body: Data? { get set }
    /// The request's timeout in seconds (F-07 `@Timeout`), or nil to keep
    /// the transport's default. This is a protocol REQUIREMENT (not just an
    /// extension member) on purpose: `Provider` assigns it through
    /// `any PapyrusRequest`, and only a requirement dispatches that
    /// assignment dynamically to the conformer's implementation — an
    /// extension-only member binds statically to the no-op below and the
    /// value never arrives (verified 2026-07-08).
    var timeout: TimeInterval? { get set }
}

extension PapyrusRequest {
    /// Default witness: conformers that predate `timeout` compile unchanged
    /// and silently ignore assignments to it.
    public var timeout: TimeInterval? {
        get { nil }
        set { }
    }
}
