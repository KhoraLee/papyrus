import HTTPTypes
import XCTest
@testable import Papyrus

final class ProviderTests: XCTestCase {
    func testProvider() {
        let provider = Provider(baseURL: "foo", http: TestHTTPService())
        let req = provider.newBuilder(method: "bar", path: "baz")
        XCTAssertEqual(req.baseURL, "foo")
        XCTAssertEqual(req.method, "bar")
        XCTAssertEqual(req.path, "baz")
    }

    func testNewBuilderUsesCustomCoderProvider() {
        let provider = Provider(
            baseURL: "foo",
            http: TestHTTPService(),
            provider: URLFormCoderProvider()
        )
        let req = provider.newBuilder(method: "POST", path: "baz")
        XCTAssertEqual(req.requestBodyEncoder.contentType, "application/x-www-form-urlencoded")
    }

    /// Compile-time check: `Provider` conforms to `Sendable` — verified by
    /// the compiler (not `@unchecked`) now that `RequestModifier` requires
    /// `Sendable`.
    func testProviderIsSendable() {
        requiresSendable(Provider.self)
    }
}

private struct URLFormCoderProvider: CoderProvider {
    func provideHttpBodyEncoder() -> any HTTPBodyEncoder { .urlForm() }
    func provideHttpBodyDecoder() -> any HTTPBodyDecoder { .urlForm() }
    func provideQueryEncoder() -> URLEncodedFormEncoder { URLEncodedFormEncoder() }
    func provideQueryDecoder() -> URLEncodedFormDecoder { URLEncodedFormDecoder() }
}

private struct TestHTTPService: HTTPService {
    func build(method: String, url: URL, headers: HTTPFields, body: Data?) -> any PapyrusRequest {
        fatalError()
    }
    
    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        fatalError()
    }
    
    func request(_ req: any PapyrusRequest, completionHandler: @escaping (any PapyrusResponse) -> Void) {

    }
}
