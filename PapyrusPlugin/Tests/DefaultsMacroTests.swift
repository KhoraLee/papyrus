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

    // MARK: - @Default custom values

    func testDefaultMarkerLiteralAndPriorityOverNil() {
        // limit gets the marker value; offset (optional, unmarked) gets
        // nil; a marked OPTIONAL parameter takes the marker value instead
        // of nil (priority rule).
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            protocol Telegram {
                @Default(["limit": 20, "mode": "fast"])
                @GET("/getUpdates")
                func updates(offset: Query<Int?>, limit: Query<Int>, mode: Query<String?>) async throws -> String
            }
            """
        } expansion: {
            """
            protocol Telegram {
                @Default(["limit": 20, "mode": "fast"])
                @GET("/getUpdates")
                func updates(offset: Query<Int?>, limit: Query<Int>, mode: Query<String?>) async throws -> String
            }

            extension Telegram {
                func updates(offset: Query<Int?> = nil, limit: Query<Int> = 20, mode: Query<String?> = "fast") async throws -> String {
                    try await updates(offset: offset, limit: limit, mode: mode)
                }
            }
            """
        }
    }

    func testDefaultMarkerNonLiteralExpressionPreserved() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            protocol Files {
                @Papyrus.Default(["mode": Config.slow])
                @GET("/list")
                func list(mode: Query<Int>) async throws
            }
            """
        } expansion: {
            """
            protocol Files {
                @Papyrus.Default(["mode": Config.slow])
                @GET("/list")
                func list(mode: Query<Int>) async throws
            }

            extension Files {
                func list(mode: Query<Int> = Config.slow) async throws {
                    try await list(mode: mode)
                }
            }
            """
        }
    }

    func testDefaultMarkerUnknownParameterDiagnosed() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            protocol Files {
                @Default(["limt": 20])
                @GET("/list")
                func list(limit: Query<Int>) async throws
            }
            """
        } diagnostics: {
            """
            @Defaults
            protocol Files {
                @Default(["limt": 20])
                          ┬─────
                          ╰─ 🛑 @Default names an unknown parameter 'limt' — list has: limit.
                @GET("/list")
                func list(limit: Query<Int>) async throws
            }
            """
        }
    }

    func testDefaultMarkerInterpolatedKeyDiagnosed() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            protocol Files {
                @Default(["\\(name)": 20])
                @GET("/list")
                func list(limit: Query<Int>) async throws
            }
            """
        } diagnostics: {
            #"""
            @Defaults
            protocol Files {
                @Default(["\(name)": 20])
                          ┬────────
                          ╰─ 🛑 @Default keys must be plain string literals naming a parameter (no interpolation).
                @GET("/list")
                func list(limit: Query<Int>) async throws
            }
            """#
        }
    }

    func testDefaultMarkerNonDictionaryArgumentDiagnosed() {
        assertMacro(["Defaults": DefaultsMacro.self]) {
            """
            @Defaults
            protocol Files {
                @Default(someValues)
                @GET("/list")
                func list(limit: Query<Int>) async throws
            }
            """
        } diagnostics: {
            """
            @Defaults
            protocol Files {
                @Default(someValues)
                ┬───────────────────
                ╰─ 🛑 @Default takes a dictionary literal mapping parameter names to values, e.g. @Default(["limit": 20]).
                @GET("/list")
                func list(limit: Query<Int>) async throws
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
            ╰─ ⚠️ '@Defaults' has no effect here: no endpoint has an optional parameter or a '@Default' marker.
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
