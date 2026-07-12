import SwiftSyntax
import SwiftSyntaxMacros

/// How the macros treat a Swift attribute found on an `@API` / `@Mock` /
/// `@Routes` protocol or on one of its endpoint functions.
///
/// Classification is decided here, in exactly one place, and shared by
/// parsing (which consumes the Papyrus DSL) and every generation site (which
/// re-emits preserved attributes on generated types and members). The macros
/// only choose *where* a preserved attribute is attached, never *whether*.
enum AttributeClassification {
    /// Papyrus's own DSL: endpoint modifiers (`@Headers`, `@JSON`, ...),
    /// HTTP method attributes (`@GET`, `@HTTP`, ...), and the macro entry
    /// points (`@API`, `@Mock`, `@Routes`). Consumed during parsing and
    /// never preserved: carrying one of these onto generated code would
    /// trigger `error: recursive expansion of macro`.
    case papyrusDSL

    /// Attributes guaranteed not to compile on the generated declaration
    /// (`@objc`: the generated type is not an Objective-C class;
    /// `@inlinable`: the generated body references private members).
    /// Dropped, with a warning naming the attribute and the reason —
    /// never silently.
    case incompatible(reason: String)

    /// Attributes known to never affect actor isolation (`@available`,
    /// `@discardableResult`, ...). Preserved verbatim; the member-level
    /// `nonisolated` stays.
    case knownSafe

    /// `@MainActor` — the standard global actor, known to isolate. On a
    /// *function* it is preserved verbatim and suppresses that member's
    /// `nonisolated` (the two cannot be combined). On the *protocol* it is
    /// dropped from the generated type, silently: every Papyrus endpoint is
    /// `async throws`, and a `nonisolated` async member legally witnesses a
    /// `@MainActor` async requirement, so the generated type conforms
    /// without inheriting the isolation — and stays constructible and
    /// callable from any isolation domain.
    case isolating

    /// Any unrecognized attribute, which could be a custom global actor.
    /// On a *function* it takes the same conservative path as `isolating`:
    /// preserved verbatim AND suppresses the member-level `nonisolated`,
    /// which cannot be combined with an isolation attribute. Knowingly
    /// imperfect — an unknown *non*-isolation attribute also suppresses
    /// `nonisolated`.
    ///
    /// On the *protocol* it is dropped from the generated type — protocol
    /// scope gives no hint what re-emitting it on a struct/class would
    /// mean — but with a warning, unlike `isolating`: if it *is* a global
    /// actor the nonisolated-witness scheme makes dropping safe, but
    /// Papyrus cannot know that, so the user is told instead of losing the
    /// attribute silently.
    case potentiallyIsolating
}

extension AttributeClassification {
    init(_ attribute: AttributeSyntax) {
        // Match on the `Papyrus.`-normalized name so qualified spellings
        // (`@Papyrus.Headers`) classify exactly like bare ones.
        let name = attribute.normalizedName
        self = if Self.papyrusDSLNames.contains(name) {
            .papyrusDSL
        } else if let reason = Self.incompatibleReasons[name] {
            .incompatible(reason: reason)
        } else if Self.knownSafeNames.contains(name) {
            .knownSafe
        } else if Self.isolatingNames.contains(name) {
            .isolating
        } else {
            .potentiallyIsolating
        }
    }

    /// Every attribute name owned by the Papyrus DSL. Name-based on purpose:
    /// a malformed DSL attribute (e.g. `@Headers` without arguments) is
    /// still Papyrus's and must not leak into generated code.
    private static let papyrusDSLNames: Set<String> = API.httpMethods
        .union(EndpointAttribute.names)
        .union(macroEntryPoints)
        .union(functionMarkers)

    /// The attached macros that generate implementations from a protocol.
    private static let macroEntryPoints: Set<String> = ["API", "Mock", "Routes", "Defaults"]

    /// Function-level markers consumed by another macro's expansion
    /// (`@Default` is read by `@Defaults`) — Papyrus DSL, never preserved.
    private static let functionMarkers: Set<String> = ["Default"]

    /// Attributes guaranteed not to compile on the generated declarations,
    /// with the reason included in the dropped-attribute warning.
    private static let incompatibleReasons: [String: String] = [
        "objc": "the generated type cannot be exposed to Objective-C",
        "objcMembers": "the generated type cannot be exposed to Objective-C",
        "nonobjc": "the generated members are never exposed to Objective-C",
        "inlinable": "the generated body references private members",
        "_transparent": "the generated body references private members",
    ]

    /// Attribute names known to isolate the declaration they are attached
    /// to. `@MainActor` is the only standard global actor; custom global
    /// actors cannot be enumerated and land in `potentiallyIsolating`.
    private static let isolatingNames: Set<String> = ["MainActor"]

    /// Attribute names that are known to never affect actor isolation.
    private static let knownSafeNames: Set<String> = [
        "available",
        "backDeployed",
        "discardableResult",
        "inline",
        "preconcurrency",
        "usableFromInline",
        "_disfavoredOverload",
    ]
}

/// A non-DSL Swift attribute (`@available`, `@MainActor`, ...) found on an
/// API protocol or endpoint function, carried through parsing so the
/// generation sites can decide how to re-emit it.
struct SwiftAttribute {
    let classification: AttributeClassification
    /// The user's original spelling, re-emitted verbatim when preserved.
    let text: String
    /// The attribute's syntax node, kept for anchoring diagnostics.
    let syntax: AttributeSyntax

    /// `nil` for Papyrus DSL attributes: those are consumed into
    /// `EndpointAttribute` / method + path during parsing instead of being
    /// carried to generation.
    init?(_ attribute: AttributeSyntax) {
        let classification = AttributeClassification(attribute)
        if case .papyrusDSL = classification {
            return nil
        }

        self.classification = classification
        self.text = attribute.trimmedDescription
        self.syntax = attribute
    }
}

extension [SwiftAttribute] {
    /// Emits one warning per known-incompatible attribute, anchored at that
    /// attribute. Every macro that drops these must call this — dropping is
    /// never silent.
    func diagnoseIncompatible(in context: some MacroExpansionContext) {
        for attribute in self {
            if case .incompatible(let reason) = attribute.classification {
                context.diagnose(PapyrusDiagnostic.warning(
                    "'@\(attribute.syntax.name)' is dropped from the generated declaration: \(reason)",
                    id: "unsupportedAttribute",
                    at: attribute.syntax
                ))
            }
        }
    }

    /// The attribute spellings to re-emit on a generated *member* from the
    /// requirement function's own attributes, warning once for each
    /// known-incompatible attribute dropped on the way. A witness must
    /// match its requirement's isolation, so function-level isolation
    /// attributes are preserved (and suppress that member's `nonisolated`
    /// via `suppressesNonisolated`).
    func preserved(diagnosing context: some MacroExpansionContext) -> [String] {
        diagnoseIncompatible(in: context)
        return compactMap { attribute in
            switch attribute.classification {
            case .papyrusDSL, .incompatible:
                nil
            case .knownSafe, .isolating, .potentiallyIsolating:
                attribute.text
            }
        }
    }

    /// The attribute spellings to re-emit on a generated *type* from the
    /// protocol's attributes (MC-C9): only those known to never affect
    /// isolation (`@available`, ...), warning once for each
    /// known-incompatible attribute dropped on the way.
    ///
    /// Protocol-level isolation deliberately does NOT reach the generated
    /// type — and does not suppress its members' `nonisolated`. Every
    /// Papyrus endpoint is `async throws`, and a `nonisolated` async member
    /// legally witnesses an isolated async requirement, so a `@MainActor
    /// protocol`'s generated type conforms while staying constructible,
    /// mockable, and callable from any isolation domain. `@MainActor` is
    /// dropped silently — that scheme is exactly why nothing is lost. An
    /// unrecognized protocol-level attribute is dropped with a warning:
    /// Papyrus cannot tell whether the nonisolated-witness argument applies
    /// to it, so the user is told instead of losing it silently.
    func preservedOnType(diagnosing context: some MacroExpansionContext) -> [String] {
        diagnoseIncompatible(in: context)
        for attribute in self {
            if case .potentiallyIsolating = attribute.classification {
                context.diagnose(PapyrusDiagnostic.warning(
                    "'@\(attribute.syntax.name)' is not propagated from the protocol to the generated type: Papyrus does not recognize it. If it is a global actor, the generated type still conforms — its nonisolated async members satisfy isolated async requirements.",
                    id: "unpropagatedProtocolAttribute",
                    at: attribute.syntax
                ))
            }
        }
        return knownSafeTexts
    }

    /// The spellings of attributes known to never affect isolation
    /// (`@available`, `@discardableResult`, ...), for generated helpers that
    /// are not protocol witnesses (the mock-registration functions):
    /// availability must still match the signature's types, but isolation
    /// attributes stay off so the helper remains callable from any isolation
    /// domain. Emits no diagnostics — the witness's
    /// `preserved(diagnosing:)` call already warned about dropped
    /// incompatible attributes.
    var knownSafeTexts: [String] {
        compactMap { attribute in
            if case .knownSafe = attribute.classification {
                attribute.text
            } else {
                nil
            }
        }
    }

    /// Whether the member-level `nonisolated` must be suppressed because a
    /// preserved attribute may isolate the declaration. Only meaningful for
    /// *function*-level attributes: protocol-level isolation never reaches
    /// the generated type (see `preservedOnType(diagnosing:)`).
    var suppressesNonisolated: Bool {
        contains { attribute in
            switch attribute.classification {
            case .isolating, .potentiallyIsolating:
                true
            case .papyrusDSL, .incompatible, .knownSafe:
                false
            }
        }
    }
}
