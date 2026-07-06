import SwiftDiagnostics
import SwiftSyntax

/// A diagnostic emitted by the Papyrus macros, rendered by the compiler at
/// the syntax node it is attached to instead of at the macro attribute.
struct PapyrusDiagnostic: DiagnosticMessage {
    let message: String
    let severity: DiagnosticSeverity
    let diagnosticID: MessageID

    init(_ message: String, id: String, severity: DiagnosticSeverity) {
        self.message = message
        self.severity = severity
        self.diagnosticID = MessageID(domain: "PapyrusPlugin", id: id)
    }

    /// Attaches this message to the offending node.
    func at(_ node: some SyntaxProtocol) -> Diagnostic {
        Diagnostic(node: node, message: self)
    }
}

extension PapyrusDiagnostic {
    /// An error to `throw` out of parsing or validation. The macro driver
    /// unpacks a thrown `DiagnosticsError` and renders each contained
    /// diagnostic at its own node, so parse functions keep their plain
    /// throwing control flow without threading a `MacroExpansionContext`.
    static func error(
        _ message: String,
        id: String,
        at node: some SyntaxProtocol
    ) -> DiagnosticsError {
        error(message, id: id, at: [node])
    }

    /// Same as `error(_:id:at:)`, anchored to several offending nodes at
    /// once. Each node gets its own rendered diagnostic.
    static func error(
        _ message: String,
        id: String,
        at nodes: [some SyntaxProtocol]
    ) -> DiagnosticsError {
        let message = PapyrusDiagnostic(message, id: id, severity: .error)
        return DiagnosticsError(diagnostics: nodes.map { message.at($0) })
    }

    /// A warning. Unlike errors, warnings must not abort the expansion, so
    /// they cannot be thrown (`DiagnosticsError` requires at least one
    /// error-severity diagnostic); pass the result to
    /// `MacroExpansionContext.diagnose(_:)`.
    static func warning(
        _ message: String,
        id: String,
        at node: some SyntaxProtocol
    ) -> Diagnostic {
        PapyrusDiagnostic(message, id: id, severity: .warning).at(node)
    }
}
