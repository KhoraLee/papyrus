import Foundation

/// An `Interceptor` that logs requests based on a condition
public struct CurlLogger {
    public typealias LogHandler = @Sendable (String) -> Void
    public enum Condition: Sendable {
        case always

        /// Only log when the request failed: the returned response carries a
        /// transport error (`error != nil`), has a non-2xx status code, or the
        /// downstream chain threw. Note that the standard `URLSession` service
        /// reports transport failures on the response rather than by throwing,
        /// so all three are checked. A `nil` status code is not considered a
        /// failure (mock/test-double convention, same as `validate()`).
        case onError
    }
    
    let logHandler: LogHandler
    let condition: Condition
    
    /// An `Interceptor` that calls a logHandler with a request based on a condition
    /// - Parameters:
    ///   - condition: must be met for the logging function to be called
    ///   - logHandler: a function that implements logging. defaults to `print()`
    public init(when condition: Condition, using logHandler: @escaping LogHandler = { print($0) }) {
        self.condition = condition
        self.logHandler = logHandler
    }
}

extension CurlLogger: Interceptor {
    public func intercept(req: any PapyrusRequest, next: Next) async throws -> any PapyrusResponse {
        if condition == .always {
            logHandler(req.curl(sortedHeaders: true))
        }

        do {
            let res = try await next(req)
            if condition == .onError {
                let non2xx = res.statusCode.map { !(200..<300).contains($0) } ?? false
                if res.error != nil || non2xx {
                    logHandler(req.curl(sortedHeaders: true))
                }
            }
            return res
        } catch {
            if condition == .onError {
                logHandler(req.curl(sortedHeaders: true))
            }
            throw error
        }
    }
}

public extension PapyrusRequest {
    /// Create a cURL command from this instance
    ///
    /// - Parameter sortedHeaders: sort headers in output
    /// - Returns: cURL Command
    func curl(sortedHeaders: Bool = false) -> String {
        let lineSeparator = " \\\n"
        var components = [String]()

        // Add URL on same line
        if let url {
            components.append("curl \(url.absoluteString.shellQuoted)")
        } else {
            components.append("curl")
        }

        // Add method
        components.append("-X \(method)")

        // Add headers (unsorted output follows HTTPFields insertion order).
        // One -H per name, joined like the URLRequest bridge ("; " for
        // Cookie, ", " otherwise): curl only sends the LAST of duplicate
        // -H names, so per-field emission would misrepresent the wire.
        var seenNames = Set<String>()
        let headerOptions = headers.compactMap { field -> String? in
            guard seenNames.insert(field.name.canonicalName).inserted,
                  let joined = headers[field.name] else { return nil }
            return "-H \("\(field.name.rawName): \(joined)".shellQuoted)"
        }
        components += sortedHeaders ? headerOptions.sorted() : headerOptions

        // Add body
        if let body {
            let bodyString = String(data: body, encoding: .utf8) ?? ""
            components.append("-d \(bodyString.shellQuoted)")
        }

        return components.joined(separator: lineSeparator)
    }
}

extension String {
    /// The string wrapped in single quotes for safe interpolation into a
    /// POSIX shell command, with embedded single quotes escaped as `'\''`.
    fileprivate var shellQuoted: String {
        "'" + replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
