import Foundation
import SwiftSyntax
import SwiftSyntaxMacros

/// `@Defaults` (F-09, upstream #31/#45): generates a protocol extension
/// with default-argument wrapper overloads. Protocol requirements cannot
/// carry default arguments (compiler limitation, #31), but an extension
/// overload that defaults its parameters and forwards to the requirement
/// can — and, living on the protocol, it serves generated `…API` structs
/// and `…Mock` classes alike (the maintainer's own design guidance on #45).
public struct DefaultsMacro: ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard declaration.is(ProtocolDeclSyntax.self) else {
            throw PapyrusDiagnostic.error(
                "@Defaults can only be attached to a protocol.",
                id: "defaultsPlacement",
                at: node
            )
        }

        let api = try API.parse(declaration)
        let wrappers = try api.endpoints.compactMap { try defaultingWrapper(for: $0, access: api.access) }

        guard !wrappers.isEmpty else {
            context.diagnose(PapyrusDiagnostic.warning(
                "'@Defaults' has no effect here: no endpoint has an optional parameter or a '@Default' marker.",
                id: "defaultsNoEffect",
                at: node
            ))
            return []
        }

        let extensionDeclaration = Declaration("extension \(type.trimmedDescription)", isType: true) {
            wrappers
        }

        guard let extensionSyntax = extensionDeclaration.declSyntax().as(ExtensionDeclSyntax.self) else {
            throw PapyrusDiagnostic.error(
                "@Defaults failed to build a valid extension — please report this.",
                id: "defaultsInternal",
                at: node
            )
        }

        return [extensionSyntax]
    }

    /// The wrapper overload for one endpoint, or nil when nothing on it
    /// can be defaulted. Same signature as the requirement, marker values
    /// first then optionals defaulted to nil, body forwarding every
    /// argument — the call dispatches to the conformer's witness (verified
    /// 07-08: existential calls reach the implementation, no ambiguity or
    /// recursion).
    private static func defaultingWrapper(for endpoint: API.Endpoint, access: String?) throws -> Declaration? {
        let markerValues = try markerValues(for: endpoint)
        guard !markerValues.isEmpty || endpoint.parameters.contains(where: { isOptional($0.type) }) else {
            return nil
        }

        let parameters = endpoint.parameters.map { parameter -> String in
            let names = [parameter.label, parameter.name].compactMap { $0 }.joined(separator: " ")
            // A marker value overrides the automatic nil (F-09 priority).
            let defaultSuffix: String = if let value = markerValues[parameter.name] {
                " = \(value)"
            } else if isOptional(parameter.type) {
                " = nil"
            } else {
                ""
            }
            return "\(names): \(parameter.type)\(defaultSuffix)"
        }

        let forwarded = endpoint.parameters.map { parameter -> String in
            if parameter.label == "_" {
                return parameter.name
            }

            return "\(parameter.label ?? parameter.name): \(parameter.name)"
        }

        let generics = endpoint.genericParameterClause?.trimmedDescription ?? ""
        let whereClause = endpoint.genericWhereClause.map { " \($0.trimmedDescription)" } ?? ""
        let returnClause = endpoint.responseType.map { " -> \($0)" } ?? ""
        // Only @available is mirrored (call availability must match); other
        // attributes would need per-attribute semantics on a separate
        // declaration (decision 3). No `nonisolated`: a delegating
        // extension member follows the protocol's isolation naturally
        // (decision 2; SE-0466 harness case).
        let available = endpoint.swiftAttributes
            .filter { $0.syntax.normalizedName == "available" }
            .map(\.text)

        return Declaration("func \(endpoint.name)\(generics)(\(parameters.joined(separator: ", "))) async throws\(returnClause)\(whereClause)") {
            "try await \(endpoint.name)(\(forwarded.joined(separator: ", ")))"
        }
        .access(access)
        .attributes(available)
    }

    /// The `@Default(["name": value])` marker's mapping for this endpoint:
    /// parameter internal name → value expression TEXT (preserved verbatim,
    /// like `@Timeout` arguments — non-literals such as `Config.slow` are
    /// evaluated where the generated extension compiles). Keys must be
    /// plain string literals naming real parameters; anything else is
    /// diagnosed here rather than silently ignored (spec requirement).
    private static func markerValues(for endpoint: API.Endpoint) throws -> [String: String] {
        guard let marker = endpoint.defaultsMarker else {
            return [:]
        }

        guard case let .argumentList(arguments) = marker.arguments,
              let dictionary = arguments.first?.expression.as(DictionaryExprSyntax.self) else {
            throw PapyrusDiagnostic.error(
                "@Default takes a dictionary literal mapping parameter names to values, e.g. @Default([\"limit\": 20]).",
                id: "defaultInvalidKey",
                at: marker
            )
        }

        guard case let .elements(elements) = dictionary.content else {
            // `[:]` parses as the `.colon` case — an empty marker defaults
            // nothing.
            return [:]
        }

        let parameterNames = endpoint.parameters.map(\.name)
        var values: [String: String] = [:]
        for element in elements {
            guard let key = element.key.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                // representedLiteralValue is nil for interpolations too.
                throw PapyrusDiagnostic.error(
                    "@Default keys must be plain string literals naming a parameter (no interpolation).",
                    id: "defaultInvalidKey",
                    at: element.key
                )
            }

            guard parameterNames.contains(key) else {
                throw PapyrusDiagnostic.error(
                    "@Default names an unknown parameter '\(key)' — \(endpoint.name) has: \(parameterNames.joined(separator: ", ")).",
                    id: "defaultUnknownParameter",
                    at: element.key
                )
            }

            values[key] = element.value.trimmedDescription
        }

        return values
    }

    /// Whether `= nil` can default this parameter: the type itself is
    /// optional (`String?`/`Optional<String>`), or it is a single-argument
    /// wrapper over an optional (`Query<String?>` — the marker typealiases
    /// are transparent). Multi-argument generics (`[String: Int?]` spelled
    /// as `Dictionary<String, Int?>`) are not themselves optional.
    private static func isOptional(_ type: String) -> Bool {
        let normalized = type.strippingPapyrusNamespace
        if normalized.hasSuffix("?") || normalized.hasPrefix("Optional<") {
            return true
        }

        guard let open = normalized.firstIndex(of: "<"), normalized.hasSuffix(">") else {
            return false
        }

        let inner = String(normalized[normalized.index(after: open)..<normalized.index(before: normalized.endIndex)])
            .trimmingCharacters(in: .whitespaces)
        var depth = 0
        for character in inner {
            switch character {
            case "(", "<", "[": depth += 1
            case ")", ">", "]": depth -= 1
            case "," where depth == 0: return false
            default: break
            }
        }

        return inner.hasSuffix("?") || inner.strippingPapyrusNamespace.hasPrefix("Optional<")
    }
}
