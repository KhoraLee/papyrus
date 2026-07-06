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

    var papyrusPathParameters: [String] {
        components(separatedBy: "/").compactMap(\.extractParameter)
    }

    private var extractParameter: String? {
        if hasPrefix(":") {
            String(dropFirst())
        } else if hasPrefix("{") && hasSuffix("}") {
            String(dropFirst().dropLast())
        } else {
            nil
        }
    }
}
