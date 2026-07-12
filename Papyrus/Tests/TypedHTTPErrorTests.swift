import HTTPTypes
import XCTest
@testable import Papyrus

/// F-02: `validate(errorType:using:)` and `decodeError(_:using:)` — typed
/// decoding of non-2xx response bodies.
final class TypedHTTPErrorTests: XCTestCase {

    private struct APIErrorPayload: Codable, Sendable, Equatable {
        let code: Int
        let message: String
    }

    private let payloadJSON = Data(#"{"code": 7, "message": "invalid name"}"#.utf8)

    // MARK: - validate(errorType:using:)

    func testNon2xxWithDecodableBodyThrowsTypedHTTPError() {
        let response = ScriptedResponse(body: payloadJSON, statusCode: 422)
        XCTAssertThrowsError(try response.validate(errorType: APIErrorPayload.self, using: .json())) { error in
            guard let typed = error as? TypedHTTPError<APIErrorPayload> else {
                return XCTFail("Expected TypedHTTPError<APIErrorPayload>, got \(error)")
            }

            XCTAssertEqual(typed.payload, APIErrorPayload(code: 7, message: "invalid name"))
            XCTAssertEqual(typed.statusCode, 422)
            XCTAssertEqual(typed.errorDescription, "Unsuccessful status code: 422. Decoded APIErrorPayload.")
        }
    }

    func testUndecodableBodyFallsBackToPlainValidateError() {
        // An HTML error page must not mask the HTTP error with a
        // DecodingError — the fallback is exactly what validate() throws.
        let response = ScriptedResponse(body: Data("<html>oops</html>".utf8), statusCode: 500)
        XCTAssertThrowsError(try response.validate(errorType: APIErrorPayload.self, using: .json())) { error in
            guard let papyrusError = error as? PapyrusError else {
                return XCTFail("Expected PapyrusError, got \(error)")
            }

            XCTAssertEqual(papyrusError.message, "Unsuccessful status code: 500.")
            XCTAssertEqual(papyrusError.response?.statusCode, 500)
        }
    }

    func testMissingBodyFallsBackToPlainValidateError() {
        let response = ScriptedResponse(body: nil, statusCode: 404)
        XCTAssertThrowsError(try response.validate(errorType: APIErrorPayload.self, using: .json())) { error in
            guard let papyrusError = error as? PapyrusError else {
                return XCTFail("Expected PapyrusError, got \(error)")
            }

            XCTAssertEqual(papyrusError.message, "Unsuccessful status code: 404.")
        }
    }

    func testTransportErrorRethrownWithoutDecoding() {
        // The transport error wins even when the body would decode; the
        // throwing decoder proves no decode is attempted.
        let response = ScriptedResponse(body: payloadJSON, statusCode: 500, error: ScriptError.transport)
        XCTAssertThrowsError(try response.validate(errorType: APIErrorPayload.self, using: ThrowingBodyDecoder())) { error in
            XCTAssertEqual(error as? ScriptError, .transport)
        }
    }

    func test2xxPassesAndReturnsSelf() throws {
        let response = ScriptedResponse(body: payloadJSON, statusCode: 204)
        let validated = try response.validate(errorType: APIErrorPayload.self, using: .json())
        XCTAssertEqual(validated.statusCode, 204)
    }

    func testNilStatusCodePasses() throws {
        // m10's "undecidable means pass" contract is unchanged by the typed
        // overload.
        let response = ScriptedResponse(body: payloadJSON, statusCode: nil)
        XCTAssertNoThrow(try response.validate(errorType: APIErrorPayload.self, using: .json()))
    }

    func testKeyMappingDecoderApplied() {
        // With .snakeCase mapping, a snake_case error body decodes into a
        // camelCase payload type — the generated code passes
        // `req.responseBodyDecoder`, which carries the mapping.
        struct MappedPayload: Codable, Sendable, Equatable {
            let errorCode: Int
        }

        let decoder: any HTTPBodyDecoder = JSONDecoder().with(keyMapping: .snakeCase)
        let response = ScriptedResponse(body: Data(#"{"error_code": 9}"#.utf8), statusCode: 400)
        XCTAssertThrowsError(try response.validate(errorType: MappedPayload.self, using: decoder)) { error in
            guard let typed = error as? TypedHTTPError<MappedPayload> else {
                return XCTFail("Expected TypedHTTPError<MappedPayload>, got \(error)")
            }

            XCTAssertEqual(typed.payload, MappedPayload(errorCode: 9))
        }
    }

    // MARK: - decodeError(_:using:)

    func testDecodeErrorSucceedsRegardlessOfStatus() throws {
        // The manual path decodes on any status — even 2xx.
        for statusCode in [200, 422] {
            let response = ScriptedResponse(body: payloadJSON, statusCode: statusCode)
            let payload = try response.decodeError(APIErrorPayload.self, using: .json())
            XCTAssertEqual(payload, APIErrorPayload(code: 7, message: "invalid name"))
        }
    }

    func testDecodeErrorSurfacesDecodingErrorAsIs() {
        // No fallback on the manual path — the user asked for the decode.
        let response = ScriptedResponse(body: Data("<html>".utf8), statusCode: 500)
        XCTAssertThrowsError(try response.decodeError(APIErrorPayload.self, using: .json())) { error in
            XCTAssertTrue(error is DecodingError, "Expected DecodingError, got \(error)")
        }
    }

    func testDecodeErrorThrowsPapyrusErrorForMissingBody() {
        for body in [nil, Data()] {
            let response = ScriptedResponse(body: body, statusCode: 500)
            XCTAssertThrowsError(try response.decodeError(APIErrorPayload.self, using: .json())) { error in
                guard let papyrusError = error as? PapyrusError else {
                    return XCTFail("Expected PapyrusError, got \(error)")
                }

                XCTAssertTrue(papyrusError.message.contains("nil or empty"))
            }
        }
    }
}

private enum ScriptError: Error, Equatable {
    case transport
}

private struct ScriptedResponse: PapyrusResponse {
    var request: (any PapyrusRequest)? = nil
    var body: Data? = nil
    var headers: HTTPFields? = nil
    var statusCode: Int? = nil
    var error: (any Error)? = nil
}

/// Fails the test if consulted; proves a path never decodes.
private struct ThrowingBodyDecoder: HTTPBodyDecoder {
    struct DecoderUnexpectedlyUsed: Error {}

    func decode<D: Decodable>(_ type: D.Type, from: Data) throws -> D {
        throw DecoderUnexpectedlyUsed()
    }

    func with(keyMapping: KeyMapping) -> ThrowingBodyDecoder {
        self
    }
}
