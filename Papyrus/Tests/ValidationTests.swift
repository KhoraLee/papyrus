import XCTest
@testable import Papyrus

/// Characterization tests pinning the CURRENT behavior of
/// `PapyrusResponse.validate()` and the `decode(_:using:)` overloads ahead of
/// the planned concurrency refactor. These tests describe what the code does
/// today, not necessarily what it should do — see the audit NOTEs inline.
final class ValidationTests: XCTestCase {

    // MARK: validate()

    func testValidatePassesFor2xxStatusCodes() throws {
        for statusCode in [200, 201, 204, 299] {
            let response = ScriptedResponse(statusCode: statusCode)
            let validated = try response.validate()
            // validate() returns self for chaining.
            XCTAssertEqual(validated.statusCode, statusCode)
        }
    }

    func testValidateThrowsPapyrusErrorForNon2xxStatusCodes() {
        for statusCode in [100, 199, 300, 301, 404, 500] {
            let response = ScriptedResponse(statusCode: statusCode)
            XCTAssertThrowsError(try response.validate()) { error in
                guard let papyrusError = error as? PapyrusError else {
                    return XCTFail("Expected PapyrusError, got \(error)")
                }

                // Pin the exact message shape.
                XCTAssertEqual(papyrusError.message, "Unsuccessful status code: \(statusCode).")
                // The failing response is attached; the request passes through
                // from the response (nil here).
                XCTAssertEqual(papyrusError.response?.statusCode, statusCode)
                XCTAssertNil(papyrusError.request)
            }
        }
    }

    func testValidateThrowsTransportErrorBeforeCheckingStatusCode() {
        // The `error` property is checked first and the ORIGINAL error is
        // rethrown as-is (not wrapped in PapyrusError), even when the status
        // code is also bad.
        for statusCode in [200, 500] {
            let response = ScriptedResponse(statusCode: statusCode, error: ScriptError.transport)
            XCTAssertThrowsError(try response.validate()) { error in
                XCTAssertEqual(error as? ScriptError, .transport)
            }
        }
    }

    func testValidatePassesWhenStatusCodeIsNil() throws {
        // m10 (resolved 2026-07-12 — pinned CONTRACT): a response with no
        // status code and no error validates successfully. "Undecidable means
        // pass" keeps status-less test doubles and custom services usable;
        // documented on validate().
        let response = ScriptedResponse(statusCode: nil)
        XCTAssertNoThrow(try response.validate())

        // The Data? decode overload (which validates) also lets it through.
        let body = Data("raw".utf8)
        let bodied = ScriptedResponse(body: body, statusCode: nil)
        XCTAssertEqual(try bodied.decode(Data?.self, using: JSONDecoder()), body)
    }

    func testErrorResponseFactoryValidateThrowsWrappedError() {
        let response: any PapyrusResponse = .error(ScriptError.transport)
        XCTAssertNil(response.statusCode)
        XCTAssertNil(response.body)
        XCTAssertThrowsError(try response.validate()) { error in
            XCTAssertEqual(error as? ScriptError, .transport)
        }
    }

    // MARK: decode() — Data overloads

    func testDecodeOptionalDataValidatesAndIgnoresDecoder() throws {
        // m4 (resolved 2026-07-12 — pinned CONTRACT, not a bug): the Data?
        // overload validates but never touches the decoder. Raw-body
        // semantics are load-bearing: generated `-> Data` endpoints route
        // here and must receive raw bytes, so "respecting" the decoder would
        // break them (JSONDecoder would base64-interpret raw bodies).
        let body = Data("raw-bytes".utf8)

        // The decoder is ignored: a decoder that throws on any use proves it
        // is never consulted.
        let success = ScriptedResponse(body: body, statusCode: 200)
        XCTAssertEqual(try success.decode(Data?.self, using: ThrowingBodyDecoder()), body)

        // Nil body on a successful response returns nil.
        let empty = ScriptedResponse(body: nil, statusCode: 200)
        XCTAssertNil(try empty.decode(Data?.self, using: ThrowingBodyDecoder()))

        // Validation runs: a non-2xx response throws even when a body exists.
        let failure = ScriptedResponse(body: body, statusCode: 404)
        XCTAssertThrowsError(try failure.decode(Data?.self, using: ThrowingBodyDecoder())) { error in
            XCTAssertEqual((error as? PapyrusError)?.message, "Unsuccessful status code: 404.")
        }
    }

    func testDecodeDataThrowsPapyrusErrorWhenBodyIsNil() {
        let response = ScriptedResponse(body: nil, statusCode: 200)
        XCTAssertThrowsError(try response.decode(Data.self, using: ThrowingBodyDecoder())) { error in
            guard let papyrusError = error as? PapyrusError else {
                return XCTFail("Expected PapyrusError, got \(error)")
            }

            XCTAssertEqual(papyrusError.message, "Unable to return the body of a `Response`; the body was nil.")
        }

        // The non-optional Data overload also validates (it calls through the
        // Data? overload) and ignores the decoder.
        let body = Data("raw-bytes".utf8)
        let success = ScriptedResponse(body: body, statusCode: 200)
        XCTAssertEqual(try? success.decode(Data.self, using: ThrowingBodyDecoder()), body)

        let failure = ScriptedResponse(body: body, statusCode: 404)
        XCTAssertThrowsError(try failure.decode(Data.self, using: ThrowingBodyDecoder())) { error in
            XCTAssertEqual((error as? PapyrusError)?.message, "Unsuccessful status code: 404.")
        }
    }

    // MARK: decode() — Decodable overloads

    func testDecodeDecodableSuccess() throws {
        let body = Data(#"{"name":"papyrus"}"#.utf8)
        let response = ScriptedResponse(body: body, statusCode: 200)

        let person: Person = try response.decode(Person.self, using: JSONDecoder())
        XCTAssertEqual(person, Person(name: "papyrus"))

        let optionalPerson: Person? = try response.decode(Person?.self, using: JSONDecoder())
        XCTAssertEqual(optionalPerson, Person(name: "papyrus"))
    }

    func testDecodeDecodableSkipsValidation() throws {
        // m4 (resolved 2026-07-12 — documented, unification deferred to 1.0):
        // the Decodable overloads use the decoder but NEVER validate; a 404
        // or errored response decodes happily as long as the body parses.
        // Generated endpoint code validates separately before decoding.
        let body = Data(#"{"name":"papyrus"}"#.utf8)

        let failing = ScriptedResponse(body: body, statusCode: 404)
        XCTAssertEqual(try failing.decode(Person.self, using: JSONDecoder()), Person(name: "papyrus"))

        let errored = ScriptedResponse(body: body, statusCode: 500, error: ScriptError.transport)
        XCTAssertEqual(try errored.decode(Person.self, using: JSONDecoder()), Person(name: "papyrus"))
        XCTAssertEqual(try errored.decode(Person?.self, using: JSONDecoder()), Person(name: "papyrus"))
    }

    func testDecodeDecodableMalformedBodyThrowsDecodingError() {
        let body = Data("not-json".utf8)
        let response = ScriptedResponse(body: body, statusCode: 200)

        // The decoder's own error escapes unwrapped (DecodingError for
        // JSONDecoder), for both the optional and non-optional overloads.
        XCTAssertThrowsError(try response.decode(Person.self, using: JSONDecoder())) { error in
            XCTAssertTrue(error is DecodingError, "Expected DecodingError, got \(error)")
        }
        XCTAssertThrowsError(try response.decode(Person?.self, using: JSONDecoder())) { error in
            XCTAssertTrue(error is DecodingError, "Expected DecodingError, got \(error)")
        }
    }

    func testDecodeDecodableNilBodyErrorMessageNamesTargetType() {
        // The error message names the Decodable TARGET type ("Person"), not
        // the concrete response type ("ScriptedResponse").
        let response = ScriptedResponse(body: nil, statusCode: 200)
        XCTAssertThrowsError(try response.decode(Person.self, using: JSONDecoder())) { error in
            guard let papyrusError = error as? PapyrusError else {
                return XCTFail("Expected PapyrusError, got \(error)")
            }

            XCTAssertEqual(papyrusError.message, "Unable to decode `Person` from a `Response`; body was nil.")
        }
    }

    func testDecodeOptionalDecodableReturnsNilForNilOrEmptyBody() throws {
        // The optional overload maps both nil and empty bodies to nil without
        // consulting the decoder.
        let nilBody = ScriptedResponse(body: nil, statusCode: 200)
        XCTAssertNil(try nilBody.decode(Person?.self, using: ThrowingBodyDecoder()))

        let emptyBody = ScriptedResponse(body: Data(), statusCode: 200)
        XCTAssertNil(try emptyBody.decode(Person?.self, using: ThrowingBodyDecoder()))

        // m18 (fixed): the NON-optional overload throws a descriptive
        // PapyrusError for an empty body instead of feeding empty Data to the
        // decoder and surfacing a cryptic DecodingError.
        XCTAssertThrowsError(try emptyBody.decode(Person.self, using: ThrowingBodyDecoder())) { error in
            guard let papyrusError = error as? PapyrusError else {
                return XCTFail("Expected PapyrusError, got \(error)")
            }

            XCTAssertEqual(papyrusError.message, "Unable to decode `Person` from a `Response`; the response body was empty. Use an optional return type (`Person?`) if an empty body is expected.")
        }
    }

    // MARK: PapyrusError

    func testPapyrusErrorLocalizedDescriptionIsMessage() {
        // PapyrusError conforms to LocalizedError so that
        // `error.localizedDescription` surfaces the message instead of the
        // generic Foundation fallback.
        let error = PapyrusError("something went wrong")
        XCTAssertEqual(error.localizedDescription, "something went wrong")
        XCTAssertEqual((error as any Error).localizedDescription, "something went wrong")
    }
}

// MARK: - Test doubles

private enum ScriptError: Error, Equatable {
    case transport
}

private struct Person: Codable, Equatable {
    let name: String
}

private struct ScriptedResponse: PapyrusResponse {
    var request: (any PapyrusRequest)? = nil
    var body: Data? = nil
    var headers: [String: String]? = nil
    var statusCode: Int? = nil
    var error: (any Error)? = nil
}

/// An `HTTPBodyDecoder` that fails the test if it is ever used; proves that a
/// decode path never consults the decoder.
private struct ThrowingBodyDecoder: HTTPBodyDecoder {
    struct DecoderUnexpectedlyUsed: Error {}

    func decode<D: Decodable>(_ type: D.Type, from: Data) throws -> D {
        throw DecoderUnexpectedlyUsed()
    }

    func with(keyMapping: KeyMapping) -> ThrowingBodyDecoder {
        self
    }
}
