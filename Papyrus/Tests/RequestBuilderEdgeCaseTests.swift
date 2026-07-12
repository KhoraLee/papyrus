import HTTPTypes
import XCTest
@testable import Papyrus

/// Characterization tests pinning the CURRENT behavior of `RequestBuilder`
/// edge cases: query serialization, path parameters, path normalization,
/// headers, and `KeyMapping` interaction. Where behavior looks questionable
/// it is pinned as-is with a NOTE comment referencing the audit item.
final class RequestBuilderEdgeCaseTests: XCTestCase {

    // MARK: - Query Values

    func testQueryValueSpecialCharactersPercentEncoded() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addQuery("q", value: "a b&c=d+e#f?g")
        // Everything outside RFC 3986 unreserved (alnum, -_.~) is encoded.
        XCTAssertEqual(
            try req.fullURL().absoluteString,
            "https://example.com/baz?q=a%20b%26c%3Dd%2Be%23f%3Fg"
        )
    }

    func testQueryValueUnicodePercentEncoded() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addQuery("q", value: "café ☕")
        XCTAssertEqual(
            try req.fullURL().absoluteString,
            "https://example.com/baz?q=caf%C3%A9%20%E2%98%95"
        )
    }

    func testQueryBoolValuesSerializeAsTrueFalse() throws {
        var truthy = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        truthy.addQuery("flag", value: true)
        XCTAssertEqual(try truthy.fullURL().absoluteString, "https://example.com/baz?flag=true")

        var falsy = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        falsy.addQuery("flag", value: false)
        XCTAssertEqual(try falsy.fullURL().absoluteString, "https://example.com/baz?flag=false")
    }

    func testQueryIntAndDoubleValues() throws {
        var intReq = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        intReq.addQuery("count", value: 42)
        XCTAssertEqual(try intReq.fullURL().absoluteString, "https://example.com/baz?count=42")

        var doubleReq = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        doubleReq.addQuery("ratio", value: 3.14)
        XCTAssertEqual(try doubleReq.fullURL().absoluteString, "https://example.com/baz?ratio=3.14")
    }

    func testQueryEmptyStringValueProducesBareEquals() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addQuery("q", value: "")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/baz?q=")
    }

    func testQueryArrayValuePreservesOrderAndUsesBracketKeys() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addQuery("ids", value: [3, 1, 2])
        XCTAssertEqual(
            try req.fullURL().absoluteString,
            "https://example.com/baz?ids%5B%5D=3&ids%5B%5D=1&ids%5B%5D=2"
        )
    }

    func testMultipleQueriesJoinedWithAmpersand() throws {
        // Queries are stored in a Dictionary, so relative ordering of distinct
        // keys is not deterministic. Pin the joining/prefix behavior only.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addQuery("a", value: "1")
        req.addQuery("b", value: "2")
        req.addQuery("c", value: "3")

        let url = try req.fullURL().absoluteString
        XCTAssertTrue(url.hasPrefix("https://example.com/baz?"))

        let queryPart = String(url.dropFirst("https://example.com/baz?".count))
        XCTAssertEqual(queryPart.split(separator: "&").sorted(), ["a=1", "b=2", "c=3"])
    }

    func testQueryAppendedWithAmpersandWhenPathContainsStaticQuery() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "search?sort=asc")
        req.addQuery("q", value: "x")
        XCTAssertEqual(
            try req.fullURL().absoluteString,
            "https://example.com/search?sort=asc&q=x"
        )
    }

    func testQueryAppendedWithoutPrefixWhenPathEndsInQuestionMark() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "search?")
        req.addQuery("q", value: "x")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/search?q=x")
    }

    func testPathParameterWithSingleQuestionMarkStaticQuery() throws {
        // The static query is stripped off the last component before the path
        // parameter is substituted, then re-appended.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "items/:id?next=a")
        req.addParameter("id", value: "5")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/items/5?next=a")
    }

    func testPathParameterWithQuestionMarkInsideStaticQueryValue() throws {
        // A "?" inside a static query value is legal per RFC 3986; the static
        // query starts at the FIRST "?", so the path parameter before it is
        // still substituted.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "items/:id?next=a?b")
        req.addParameter("id", value: "5")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/items/5?next=a?b")
    }

    // MARK: - Path Parameters

    func testPathParameterColonAndCurlySubstitution() throws {
        var colon = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "users/:id")
        colon.addParameter("id", value: "5")
        XCTAssertEqual(try colon.fullURL().absoluteString, "https://example.com/users/5")

        var curly = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "users/{id}")
        curly.addParameter("id", value: "5")
        XCTAssertEqual(try curly.fullURL().absoluteString, "https://example.com/users/5")
    }

    func testMultiplePathParameters() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "users/:userId/posts/:postId")
        req.addParameter("userId", value: "1")
        req.addParameter("postId", value: "2")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/users/1/posts/2")
    }

    func testPathParameterAppearingTwiceReplacesAllOccurrences() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "a/:x/:x")
        req.addParameter("x", value: "1")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/a/1/1")

        // Mixed colon/curly spellings of the same parameter are all replaced.
        var mixed = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "a/:x/{x}")
        mixed.addParameter("x", value: "2")
        XCTAssertEqual(try mixed.fullURL().absoluteString, "https://example.com/a/2/2")
    }

    func testPathParameterUnicodeValuePercentEncoded() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "tags/:tag")
        req.addParameter("tag", value: "héllo")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/tags/h%C3%A9llo")
    }

    func testPathParameterReservedCharactersPercentEncoded() throws {
        // Slash, space, "?", and "#" are encoded so a value cannot inject
        // extra path components or a query/fragment.
        var slash = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "bar/:baz")
        slash.addParameter("baz", value: "a/b")
        XCTAssertEqual(try slash.fullURL().absoluteString, "https://example.com/bar/a%2Fb")

        var queryish = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "bar/:baz")
        queryish.addParameter("baz", value: "a b?c#d")
        XCTAssertEqual(try queryish.fullURL().absoluteString, "https://example.com/bar/a%20b%3Fc%23d")

        // "&", "=", and "+" are allowed in a URL path segment and stay as-is.
        var allowed = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "bar/:baz")
        allowed.addParameter("baz", value: "a&b=c+d")
        XCTAssertEqual(try allowed.fullURL().absoluteString, "https://example.com/bar/a&b=c+d")
    }

    func testMissingPathParameterThrows() throws {
        // A template parameter with no matching addParameter must not ship
        // literally; fullURL() throws naming the missing parameter.
        for path in ["users/:id", "users/{id}", "users/:id?next=a"] {
            let req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: path)
            XCTAssertThrowsError(try req.fullURL(), "Expected \(path) to throw") { error in
                guard let error = error as? PapyrusError else {
                    return XCTFail("Expected a PapyrusError, got \(error).")
                }

                XCTAssertTrue(error.message.contains("id"))
            }
        }

        // Multiple missing parameters are all named.
        let req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "users/:userId/posts/{postId}")
        XCTAssertThrowsError(try req.fullURL()) { error in
            guard let error = error as? PapyrusError else {
                return XCTFail("Expected a PapyrusError, got \(error).")
            }

            XCTAssertTrue(error.message.contains("userId"))
            XCTAssertTrue(error.message.contains("postId"))
        }
    }

    func testStaticPathSegmentsContainingColonOrBracesAreNotParameters() throws {
        // A ":" immediately following an identifier character ("10:30") is
        // static content, not a parameter boundary (mirroring
        // `papyrusPathParameters` in the macro plugin) — only a ":" at a
        // segment start or after a non-identifier character opens a
        // parameter (see the #60 suite above). Unclosed braces are static
        // content too.
        let colonInside = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "times/10:30/details")
        XCTAssertEqual(try colonInside.fullURL().absoluteString, "https://example.com/times/10:30/details")

        let unclosedBrace = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "files/%7Bdraft")
        XCTAssertEqual(try unclosedBrace.fullURL().absoluteString, "https://example.com/files/%7Bdraft")

        // A ":" inside the static query is not a path segment at all.
        let colonInQuery = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "items?t=1:2")
        XCTAssertEqual(try colonInQuery.fullURL().absoluteString, "https://example.com/items?t=1:2")
    }

    func testExtraPathParameterWithoutPlaceholderThrows() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "users")
        req.addParameter("nope", value: "1")
        XCTAssertThrowsError(try req.fullURL()) { error in
            guard let error = error as? PapyrusError else {
                XCTFail("Expected a PapyrusError, got \(error).")
                return
            }

            // The message names the parameter and both template spellings —
            // not the whole (key, value) tuple.
            XCTAssertEqual(
                error.message,
                "Tried to set path parameter `nope` but did not find `:nope` or `{nope}` in path `users`."
            )
        }
    }

    // MARK: - Path Parameters with Literal Suffixes (upstream #60)

    func testPathParameterWithLiteralSuffixSubstituted() throws {
        // upstream #60: in "/cask/:name.json" the parameter name ends at the
        // first non-identifier character — ".json" is a literal suffix, not
        // part of the name.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "cask/:name.json")
        req.addParameter("name", value: "iterm2")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/cask/iterm2.json")
    }

    func testPathParameterWithMultiPartLiteralSuffix() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "archives/:id.tar.gz")
        req.addParameter("id", value: "v1")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/archives/v1.tar.gz")
    }

    func testMultiplePathParametersInOneSegment() throws {
        // A non-identifier character ends one parameter and a fresh ":"
        // starts the next, so one segment can hold several parameters.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "range/:from-:to")
        req.addParameter("from", value: "1")
        req.addParameter("to", value: "9")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/range/1-9")
    }

    func testCurlyPathParameterWithLiteralSuffix() throws {
        // The closing brace is an explicit boundary, so "{name}.json" works
        // the same as ":name.json".
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "cask/{name}.json")
        req.addParameter("name", value: "iterm2")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/cask/iterm2.json")
    }

    func testPathParameterWithLiteralSuffixValuePercentEncoded() throws {
        // Only the parameter value is percent-encoded; the literal suffix is
        // left as written.
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "cask/:name.json")
        req.addParameter("name", value: "a/b")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/cask/a%2Fb.json")
    }

    func testMissingPathParameterWithLiteralSuffixThrowsBareName() throws {
        // m20 interplay: the missing-parameter error names `name`, not the
        // whole segment `name.json`.
        let req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "cask/:name.json")
        XCTAssertThrowsError(try req.fullURL()) { error in
            guard let error = error as? PapyrusError else {
                return XCTFail("Expected a PapyrusError, got \(error).")
            }

            // The message quotes the full path, so "name.json" appears there
            // — assert the *parameter* is reported as `name`, not `name.json`.
            XCTAssertTrue(error.message.contains("`name`"))
            XCTAssertFalse(error.message.contains("`name.json`"))
        }
    }

    // MARK: - Path Assembly (m1: sent as written)

    func testTrailingSlashInPathIsPreserved() throws {
        // m1 (fixed 2026-07-12, same demand as upstream #67): the path is
        // sent as written — Django/Rails-style servers distinguish `/x`
        // from `/x/`.
        let req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz/")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/baz/")
    }

    func testTrailingSlashSurvivesBeforeQueryString() throws {
        // m1: the trailing slash also survives ahead of a static query.
        let req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz/?a=1")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/baz/?a=1")
    }

    func testDoubleSlashesInPathArePreserved() throws {
        // m1 (fixed 2026-07-12): empty segments the user wrote are kept —
        // they are legal per RFC 3986 and can be significant.
        let req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "a//b///c")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/a//b///c")
    }

    func testSingleLeadingSlashIsConsumedByJoining() throws {
        // m1: exactly one leading slash is the join separator (supplied by
        // fullURL), so `/baz` does not produce a double slash…
        let req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "/baz")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/baz")

        // …while additional leading slashes are treated as user content.
        let doubled = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "//baz")
        XCTAssertEqual(try doubled.fullURL().absoluteString, "https://example.com//baz")
    }

    func testEmptyPathResolvesToBaseURLWithTrailingSlash() throws {
        // m1 (contract): baseURL always gains a trailing slash, whether or
        // not it already had one.
        let withSlash = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "")
        XCTAssertEqual(try withSlash.fullURL().absoluteString, "https://example.com/")

        let withoutSlash = RequestBuilder(baseURL: "https://example.com", method: "GET", path: "")
        XCTAssertEqual(try withoutSlash.fullURL().absoluteString, "https://example.com/")
    }

    func testRootSlashPathResolvesToBaseURLWithTrailingSlash() throws {
        let req = RequestBuilder(baseURL: "https://example.com", method: "GET", path: "/")
        XCTAssertEqual(try req.fullURL().absoluteString, "https://example.com/")
    }

    // MARK: - Headers

    func testAddHeaderCamelCaseToHttpHeaderCaseTable() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        try req.addHeader("contentType", value: "a")
        try req.addHeader("xCustom", value: "b")
        try req.addHeader("xAPIKey", value: "c")
        try req.addHeader("accept", value: "d")
        try req.addHeader("X-Foo", value: "e") // already hyphenated: unchanged
        // `HTTPField.Name` equality is case-insensitive, so pin the exact
        // conversion through `rawName` — the spelling put on the wire.
        XCTAssertEqual(req.headers.map(\.name.rawName), [
            "Content-Type",
            "X-Custom",
            "X-Api-Key",
            "Accept",
            "X-Foo",
        ])
        XCTAssertEqual(req.headers.map(\.value), ["a", "b", "c", "d", "e"])
    }

    func testAddHeaderWithConversionDisabledKeepsKeyVerbatim() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        try req.addHeader("contentType", value: "a", convertToHeaderCase: false)
        XCTAssertEqual(req.headers.map(\.name.rawName), ["contentType"])
        XCTAssertEqual(req.headers.map(\.value), ["a"])
    }

    func testAddHeadersDictSkipsCaseConversion() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        try req.addHeaders(["contentType": "a", "x-lower": "b"])
        // Dictionary keys land sorted (deterministic-throw order).
        XCTAssertEqual(req.headers.map(\.name.rawName), ["contentType", "x-lower"])
        XCTAssertEqual(req.headers.map(\.value), ["a", "b"])
    }

    func testAddHeaderNilValueIsSkipped() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        let missing: String? = nil
        try req.addHeader("xCustom", value: missing)
        XCTAssertEqual(req.headers, [:])
    }

    func testAuthorizationBearer() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addAuthorization(.bearer("token123"))
        XCTAssertEqual(req.headers, [.authorization: "Bearer token123"])
    }

    func testAuthorizationBasicExactBase64() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.addAuthorization(.basic(username: "username", password: "password"))
        XCTAssertEqual(req.headers, [.authorization: "Basic dXNlcm5hbWU6cGFzc3dvcmQ="])

        var short = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        short.addAuthorization(.basic(username: "user", password: "pass"))
        XCTAssertEqual(short.headers, [.authorization: "Basic dXNlcjpwYXNz"])
    }

    // MARK: - KeyMapping

    func testKeyMappingAppliesToImplicitQueryKeysOnly() throws {
        var req = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        req.keyMapping = .snakeCase
        req.addQuery("userId", value: "1") // implicit: mapped
        req.addQuery("createdAt", value: "2", mapKey: false) // explicit: not mapped

        let url = try req.fullURL().absoluteString
        XCTAssertTrue(url.hasPrefix("https://example.com/baz?"))

        let queryPart = String(url.dropFirst("https://example.com/baz?".count))
        XCTAssertEqual(queryPart.split(separator: "&").sorted(), ["createdAt=2", "user_id=1"])
    }

    func testKeyMappingAppliesToImplicitJSONFieldKeysOnly() throws {
        var implicit = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "baz")
        implicit.keyMapping = .snakeCase
        try implicit.addField("firstName", value: "x")
        let (implicitBody, _) = try implicit.bodyAndHeaders()
        XCTAssertEqual(implicitBody.map(\.utf8String), #"{"first_name":"x"}"#)

        var explicit = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "baz")
        explicit.keyMapping = .snakeCase
        try explicit.addField("firstName", value: "x", mapKey: false)
        let (explicitBody, _) = try explicit.bodyAndHeaders()
        XCTAssertEqual(explicitBody.map(\.utf8String), #"{"firstName":"x"}"#)
    }

    func testKeyMappingAppliesToImplicitURLFormFieldKeysOnly() throws {
        var implicit = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "baz")
        implicit.keyMapping = .snakeCase
        implicit.requestBodyEncoder = URLEncodedFormEncoder()
        try implicit.addField("firstName", value: "x")
        let (implicitBody, _) = try implicit.bodyAndHeaders()
        XCTAssertEqual(implicitBody.map(\.utf8String), "first_name=x")

        var explicit = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "baz")
        explicit.keyMapping = .snakeCase
        explicit.requestBodyEncoder = URLEncodedFormEncoder()
        try explicit.addField("firstName", value: "x", mapKey: false)
        let (explicitBody, _) = try explicit.bodyAndHeaders()
        XCTAssertEqual(explicitBody.map(\.utf8String), "firstName=x")
    }

    func testKeyMappingSetAfterAddingValuesStillApplies() throws {
        // Mapping is applied lazily at encode time (fullURL/bodyAndHeaders),
        // so setting keyMapping before or after adding values is equivalent.
        var before = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        before.keyMapping = .snakeCase
        before.addQuery("userId", value: "1")

        var after = RequestBuilder(baseURL: "https://example.com/", method: "GET", path: "baz")
        after.addQuery("userId", value: "1")
        after.keyMapping = .snakeCase

        XCTAssertEqual(try before.fullURL(), try after.fullURL())
        XCTAssertEqual(try after.fullURL().absoluteString, "https://example.com/baz?user_id=1")

        var fieldsAfter = RequestBuilder(baseURL: "https://example.com/", method: "POST", path: "baz")
        try fieldsAfter.addField("firstName", value: "x")
        fieldsAfter.keyMapping = .snakeCase
        let (body, _) = try fieldsAfter.bodyAndHeaders()
        XCTAssertEqual(body.map(\.utf8String), #"{"first_name":"x"}"#)
    }
}

extension Data {
    fileprivate var utf8String: String {
        String(decoding: self, as: UTF8.self)
    }
}
