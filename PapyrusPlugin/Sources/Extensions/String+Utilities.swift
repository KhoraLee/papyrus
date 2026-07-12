import Foundation
import SwiftSyntax

extension String {
    var withoutQuotes: String {
        filter { $0 != "\"" }
    }

    var inQuotes: String {
        "\"\(self)\""
    }

    var inParentheses: String {
        "(\(self))"
    }

    // Need this since `capitalized` lowercases everything else.
    var capitalizeFirst: String {
        prefix(1).capitalized + dropFirst()
    }

    /// This string with a single leading `Papyrus.` module qualifier
    /// removed: `Papyrus.Query<Int>` becomes `Query<Int>`. Used to normalize
    /// qualified spellings for name matching only — generated code always
    /// keeps the user's original spelling.
    var strippingPapyrusNamespace: String {
        hasPrefix("Papyrus.") ? String(dropFirst("Papyrus.".count)) : self
    }

    /// All `:name`/`{name}` path-parameter names in this endpoint path, in
    /// order (upstream #60: `/cask/:name.json` yields `name` — the `.json`
    /// suffix is literal).
    ///
    /// Rules — this MUST stay character-for-character equivalent to
    /// `papyrusPathTokens` in the runtime
    /// (`Papyrus/Sources/RequestBuilder.swift`); change the two together:
    /// - A parameter starts at a `:` that sits at a boundary (segment start,
    ///   or right after a character that is not `[A-Za-z0-9_]`, or right
    ///   after another parameter) and is followed by at least one identifier
    ///   character. Its name is the maximal `[A-Za-z0-9_]+` run; whatever
    ///   follows is literal. A `:` inside an identifier run (`10:30`) is
    ///   static content.
    /// - A `{name}` parameter can sit anywhere; the closing brace is its
    ///   boundary. An unclosed or empty brace is static content.
    var papyrusPathParameters: [String] {
        split(separator: "/", omittingEmptySubsequences: false).flatMap(\.papyrusPathParameterNames)
    }

    /// Parses this type spelling as a tuple: `"(user: User, [Int])"` →
    /// `[("user", "User"), (nil, "[Int]")]`. Only depth-0 commas separate
    /// elements and only a depth-0 colon marks a label (`[String: Int]`'s
    /// colon is part of the type). Returns nil for non-tuple spellings and
    /// single-element parentheses (F-11 tuple returns). Function types as
    /// elements (`->`) are not handled — such tuples are never Decodable and
    /// fall through to the regular decode path anyway.
    var tupleReturnElements: [(label: String?, type: String)]? {
        let trimmed = trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("("), trimmed.hasSuffix(")") else { return nil }

        var elements: [(label: String?, type: String)] = []
        var current = ""
        var label: String?
        var depth = 0
        for character in trimmed.dropFirst().dropLast() {
            switch character {
            case "(", "<", "[":
                depth += 1
                current.append(character)
            case ")", ">", "]":
                depth -= 1
                current.append(character)
            case "," where depth == 0:
                elements.append((label, current.trimmingCharacters(in: .whitespaces)))
                current = ""
                label = nil
            case ":" where depth == 0 && label == nil:
                label = current.trimmingCharacters(in: .whitespaces)
                current = ""
            default:
                current.append(character)
            }
        }
        elements.append((label, current.trimmingCharacters(in: .whitespaces)))

        guard elements.count >= 2 else { return nil }
        return elements
    }
}

extension Substring {
    fileprivate var papyrusPathParameterNames: [String] {
        var names: [String] = []
        var cursor = startIndex
        var previousIsIdentifier = false

        while cursor < endIndex {
            let character = self[cursor]
            if character == ":", !previousIsIdentifier {
                let nameStart = index(after: cursor)
                var nameEnd = nameStart
                while nameEnd < endIndex, self[nameEnd].isPathParameterIdentifier {
                    nameEnd = index(after: nameEnd)
                }

                if nameEnd > nameStart {
                    names.append(String(self[nameStart..<nameEnd]))
                    cursor = nameEnd
                    previousIsIdentifier = false
                    continue
                }
            } else if character == "{" {
                let nameStart = index(after: cursor)
                if nameStart < endIndex, let close = self[nameStart...].firstIndex(of: "}"), close > nameStart {
                    names.append(String(self[nameStart..<close]))
                    cursor = index(after: close)
                    previousIsIdentifier = false
                    continue
                }
            }

            previousIsIdentifier = character.isPathParameterIdentifier
            cursor = index(after: cursor)
        }

        return names
    }
}

extension Character {
    /// `[A-Za-z0-9_]` — the characters that may make up a `:name` path
    /// parameter name.
    fileprivate var isPathParameterIdentifier: Bool {
        isASCII && (isLetter || isNumber || self == "_")
    }
}
