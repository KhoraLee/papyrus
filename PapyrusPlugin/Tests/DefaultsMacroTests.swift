import MacroTesting
@testable
import PapyrusPlugin
import XCTest

/// F-09 `@Defaults`: protocol-extension wrapper overloads that default
/// optional parameters to nil.
final class DefaultsMacroTests: XCTestCase {

    func testOptionalParametersDefaultToNil() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            public protocol Telegram {
                @GET("/sendMessage")
                func send(chatId: Query<Int>, text: Query<String>, parseMode: Query<String?>, silent: Query<Bool?>) async throws -> String
            }
            """
        } expansion: {
            """
            public protocol Telegram {
                @GET("/sendMessage")
                func send(chatId: Query<Int>, text: Query<String>, parseMode: Query<String?>, silent: Query<Bool?>) async throws -> String
            }

            extension Telegram {
                public func send(chatId: Query<Int>, text: Query<String>, parseMode: Query<String?> = nil, silent: Query<Bool?> = nil) async throws -> String {
                    try await send(chatId: chatId, text: text, parseMode: parseMode, silent: silent)
                }
            }
            """
        }
    }

    func testFunctionsWithoutOptionalsAreSkipped() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            protocol Mixed {
                @GET("/a")
                func plain(id: Query<Int>) async throws

                @GET("/b")
                func optionals(page: Query<Int?>) async throws
            }
            """
        } expansion: {
            """
            protocol Mixed {
                @GET("/a")
                func plain(id: Query<Int>) async throws

                @GET("/b")
                func optionals(page: Query<Int?>) async throws
            }

            extension Mixed {
                func optionals(page: Query<Int?> = nil) async throws {
                    try await optionals(page: page)
                }
            }
            """
        }
    }

    func testBareOptionalAndNamespacedWrapperSpellings() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            protocol Spellings {
                @GET("/x")
                func f(a: String?, b: Papyrus.Query<Int?>, c: Optional<Int>, d: Header<String>) async throws
            }
            """
        } expansion: {
            """
            protocol Spellings {
                @GET("/x")
                func f(a: String?, b: Papyrus.Query<Int?>, c: Optional<Int>, d: Header<String>) async throws
            }

            extension Spellings {
                func f(a: String? = nil, b: Papyrus.Query<Int?> = nil, c: Optional<Int> = nil, d: Header<String>) async throws {
                    try await f(a: a, b: b, c: c, d: d)
                }
            }
            """
        }
    }

    func testGenericFunctionCarriesClauses() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            protocol Generic {
                @GET("/g")
                func get<T: Decodable>(filter: Query<String?>) async throws -> T where T: Sendable
            }
            """
        } expansion: {
            """
            protocol Generic {
                @GET("/g")
                func get<T: Decodable>(filter: Query<String?>) async throws -> T where T: Sendable
            }

            extension Generic {
                func get<T: Decodable>(filter: Query<String?> = nil) async throws -> T where T: Sendable {
                    try await get(filter: filter)
                }
            }
            """
        }
    }

    func testNoOptionalsAnywhereWarnsNoEffect() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            protocol Plain {
                @GET("/a")
                func a(id: Query<Int>) async throws
            }
            """
        } diagnostics: {
            """
            @Defaults
            ┬────────
            ╰─ ⚠️ '@Defaults' has no effect here: no endpoint has an optional parameter.
            protocol Plain {
                @GET("/a")
                func a(id: Query<Int>) async throws
            }
            """
        } expansion: {
            """
            protocol Plain {
                @GET("/a")
                func a(id: Query<Int>) async throws
            }
            """
        }
    }

    func testAttachedToStructDiagnosed() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            struct NotAProtocol {
            }
            """
        } diagnostics: {
            """
            @Defaults
            ┬────────
            ╰─ 🛑 @Defaults can only be attached to a protocol.
            struct NotAProtocol {
            }
            """
        }
    }
}
