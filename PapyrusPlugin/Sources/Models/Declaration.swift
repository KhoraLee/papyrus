import Foundation
import SwiftSyntax

struct Declaration: ExpressibleByStringLiteral, Sendable {
    var text: String
    let closureParameters: String?
    /// Declarations inside a closure following `text`.
    let nested: [Declaration]?
    /// Whether this declaration introduces a type-like member container
    /// (`struct`, `class`, `enum`, `extension`, ...), whose nested
    /// declarations should be `organized()` when formatted.
    ///
    /// This is stated explicitly by the call site building the declaration —
    /// never inferred from `text`. Substring inference misclassified a
    /// generated *function* whose signature merely contained a keyword
    /// substring (a `classId` parameter, a `getInstructors` name, a
    /// `factorId` parameter) as a type, which sorted its *body statements* —
    /// hoisting `let res = try await self.provider.request(&req)` above
    /// `req.addQuery(...)`, so the request was sent before the query was
    /// added. String-literal declarations are always statements or stored
    /// properties in this DSL, so they default to `false`.
    let isType: Bool

    init(stringLiteral value: String) {
        self.init(value)
    }

    init(_ text: String, _ closureParameters: String? = nil, isType: Bool = false, nested: [Declaration]? = nil) {
        self.text = text
        self.closureParameters = closureParameters
        self.isType = isType
        self.nested = nested
    }

    init(
        _ text: String,
        _ closureParameters: String? = nil,
        isType: Bool = false,
        @DeclarationsBuilder nested: () throws -> [Declaration]
    ) rethrows {
        self.text = text
        self.closureParameters = closureParameters
        self.isType = isType
        self.nested = try nested()
    }

    func formattedString() -> String {
        guard let nested else {
            return text
        }

        let nestedOrdered = isType ? nested.organized() : nested
        let nestedFormatted = nestedOrdered
            .map { declaration in
                declaration
                    .formattedString()
                    .replacingOccurrences(of: "\n", with: "\n\t")
            }

        let closureParamterText = closureParameters.map { " \($0) in" } ?? ""
        let nestedText = nestedFormatted.joined(separator: "\n\t")
        return """
        \(text) {\(closureParamterText)
        \t\(nestedText)
        }
        """
        // Using \t screws up macro syntax highlighting
        .replacingOccurrences(of: "\t", with: "    ")
    }
    
    // MARK: Access Levels

    func access(_ level: String?) -> Declaration {
        guard let level else {
            return self
        }

        var copy = self
        copy.text = "\(level) \(text)"
        return copy
    }

    func `private`() -> Declaration {
        access("private")
    }

    func `public`() -> Declaration {
        access("public")
    }

    func `internal`() -> Declaration {
        access("internal")
    }

    func `package`() -> Declaration {
        access("package")
    }

    func `fileprivate`() -> Declaration {
        access("fileprivate")
    }

    // MARK: Isolation

    /// Prepends the `nonisolated` modifier so the member opts out of any
    /// actor isolation inferred on its enclosing type (an `@MainActor`
    /// protocol, or SE-0466 `defaultIsolation(MainActor.self)` modules).
    ///
    /// Member-level `nonisolated` is emitted instead of the type-level
    /// modifier because generated code is compiled by the *client's*
    /// compiler: the `nonisolated` type modifier requires Swift 6.1+, while
    /// member-level `nonisolated` is accepted by every compiler this package
    /// supports (5.9+).
    func nonisolated(_ condition: Bool = true) -> Declaration {
        guard condition else {
            return self
        }

        var copy = self
        copy.text = "nonisolated \(text)"
        return copy
    }

    // MARK: Attributes

    func attributes(_ attrs: [String]) -> Declaration {
        guard !attrs.isEmpty else {
            return self
        }

        var copy = self
        copy.text = attrs.joined(separator: " ") + " " + text
        return copy
    }

    // MARK: SwiftSyntax conversion

    func declSyntax() -> DeclSyntax {
        DeclSyntax(stringLiteral: formattedString())
    }

    func extensionDeclSyntax() throws -> ExtensionDeclSyntax {
        try ExtensionDeclSyntax(
            .init(stringLiteral: formattedString())
        )
    }
}

extension [Declaration] {
    /// Reorders declarations in the following manner:
    ///
    /// 1. Properties (public -> private)
    /// 2. initializers (public -> private)
    /// 3. functions (public -> private)
    ///
    /// Properties have no newlines between them, functions have a single, blank
    /// newline between them.
    fileprivate func organized() -> [Declaration] {
        self
            .sorted()
            .spaced()
    }

    private func sorted() -> [Declaration] {
        sorted { $0.sortValue < $1.sortValue }
    }

    private func spaced() -> [Declaration] {
        var declarations: [Declaration] = []
        for declaration in self {
            defer { declarations.append(declaration) }
            
            guard let last = declarations.last else {
                continue
            }

            if last.isType {
                declarations.append(.newline)
            } else if last.isProperty && !declaration.isProperty {
                declarations.append(.newline)
            } else if last.isFunction || last.isInit {
                declarations.append(.newline)
            }
        }

        return declarations
    }
}

extension Declaration {
    fileprivate var sortValue: Int {
        if isType {
            0 + accessSortValue
        } else if isProperty {
            10 + accessSortValue
        } else if isInit {
            20 + accessSortValue
        } else if !isStaticFunction {
            40 + accessSortValue
        } else {
            50 + accessSortValue
        }
    }

    var accessSortValue: Int {
        if containsWord("open") {
            0
        } else if containsWord("public") {
            1
        } else if containsWord("package") {
            2
        } else if containsWord("fileprivate") {
            4
        } else if containsWord("private") {
            5
        } else {
            3 // internal (either explicit or implicit)
        }
    }

    // `isType` is a stored property set explicitly at the call site; see its
    // documentation. The member-kind checks below still inspect `text`
    // because string-literal members (e.g. `"private let provider: ..."`)
    // carry no explicit kind — but they match whole words only, so an
    // identifier that merely contains a keyword substring (`classId`,
    // `deleteNote`, `factorId`) is never misclassified.

    fileprivate var isProperty: Bool {
        containsWord("let") || containsWord("var")
    }

    fileprivate var isStaticFunction: Bool {
        (containsWord("static") || containsWord("class")) && isFunction
    }

    fileprivate var isFunction: Bool {
        containsWord("func") && text.contains("(") && text.contains(")")
    }

    fileprivate var isInit: Bool {
        containsWord("init")
    }

    /// Whether `text` contains `word` bounded by non-identifier characters —
    /// i.e. as a standalone keyword, not as a substring of a longer
    /// identifier.
    private func containsWord(_ word: String) -> Bool {
        text
            .split { !($0.isLetter || $0.isNumber || $0 == "_") }
            .contains { $0 == word }
    }
}

extension Declaration {
    static let newline: Declaration = ""
}

@resultBuilder
struct DeclarationsBuilder {
    static func buildBlock(_ components: any DeclarationBuilderBlock...) -> [Declaration] {
        components.flatMap(\.declarations)
    }

    // MARK: Declaration literals

    static func buildExpression(_ expression: Declaration) -> Declaration {
        expression
    }

    static func buildExpression(_ expression: [Declaration]) -> [Declaration] {
        expression
    }

    static func buildExpression(_ expression: [Declaration]?) -> [Declaration] {
        expression ?? []
    }

    // MARK: `String` literals

    static func buildExpression(_ expression: String) -> Declaration {
        Declaration(expression)
    }

    static func buildExpression(_ expression: String?) -> [Declaration] {
        expression.map { [Declaration($0)] } ?? []
    }

    static func buildExpression(_ expression: [String]) -> [Declaration] {
        expression.map { Declaration($0) }
    }

    // MARK: `for`

    static func buildArray(_ components: [String]) -> [Declaration] {
        components.map { Declaration($0) }
    }

    static func buildArray(_ components: [Declaration]) -> [Declaration] {
        components
    }

    static func buildArray(_ components: [[Declaration]]) -> [Declaration] {
        components.flatMap { $0 }
    }

    // MARK: `if`

    static func buildEither(first components: [Declaration]) -> [Declaration] {
        components
    }

    static func buildEither(second components: [Declaration]) -> [Declaration] {
        components
    }

    // MARK: `Optional`

    static func buildOptional(_ component: [Declaration]?) -> [Declaration] {
        component ?? []
    }
}

protocol DeclarationBuilderBlock {
    var declarations: [Declaration] { get }
}

extension Declaration: DeclarationBuilderBlock {
    var declarations: [Declaration] { [self] }
}

extension [Declaration]: DeclarationBuilderBlock {
    var declarations: [Declaration] { self }
}
