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
