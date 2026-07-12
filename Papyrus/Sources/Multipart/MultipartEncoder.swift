import Foundation

public struct MultipartEncoder: HTTPBodyEncoder {
    public var contentType: String { "multipart/form-data; boundary=\(boundary)" }
    public let boundary: String
    private let crlf = "\r\n"

    public init(boundary: String? = nil) {
        self.boundary = boundary ?? .randomMultipartBoundary()
    }

    public func with(keyMapping: KeyMapping) -> MultipartEncoder {
        // KeyMapping isn't relevant since each part has already encoded data.
        self
    }

    public func encode(_ value: some Encodable) throws -> Data {
        // Field-enumeration path: framing follows sorted keys (a
        // Dictionary has no meaningful order).
        if let parts = value as? [String: Part] {
            return frame(parts.sorted(by: { $0.key < $1.key }).map { (name: $0.key, part: $0.value) })
        }

        // Whole-body path (upstream #62 (ii)): the top-level keyed fields
        // of any Encodable become parts, classified like enumerated fields
        // (Part passthrough / text / octet-stream / JSON). Framing follows
        // encoding order — declaration order for synthesized Codable.
        return frame(try MultipartFieldExtractor.extract(value))
    }

    private func frame(_ parts: [(name: String, part: Part)]) -> Data {
        let initialBoundary = Data("--\(boundary)\(crlf)".utf8)
        let middleBoundary = Data("\(crlf)--\(boundary)\(crlf)".utf8)
        let finalBoundary = Data("\(crlf)--\(boundary)--\(crlf)".utf8)

        var body = Data()
        for (key, part) in parts {
            body += body.isEmpty ? initialBoundary : middleBoundary
            body += partHeaderData(part, key: key)
            body += part.data
        }

        return body + finalBoundary
    }

    private func partHeaderData(_ part: Part, key: String) -> Data {
        var disposition = "form-data; name=\"\(escapedDispositionValue(part.name ?? key))\""
        if let fileName = part.fileName {
            disposition += "; filename=\"\(escapedDispositionValue(fileName))\""
        }

        var headers = ["Content-Disposition": disposition]
        if let mimeType = part.mimeType {
            headers["Content-Type"] = mimeType
        }

        let string = headers.map { "\($0): \($1)\(crlf)" }.sorted().joined() + crlf
        return Data(string.utf8)
    }

    /// Percent-encodes the characters that would break the framing of a
    /// quoted `Content-Disposition` value, following the RFC 7578 §4.2
    /// recommendation: `"` becomes %22, CR becomes %0D, LF becomes %0A.
    private func escapedDispositionValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
            .replacingOccurrences(of: "\"", with: "%22")
    }
}

extension Part {
    /// Converts an arbitrary multipart field value to a `Part` (upstream
    /// #62 mixed bodies), by type:
    /// - `String` → text part (no `Content-Type` — the standard shape for
    ///   form-data text fields)
    /// - `LosslessStringConvertible` scalars (Int, Double, Bool, ...) →
    ///   `.description` as a text part
    /// - `Data` → `application/octet-stream`
    /// - any other `Encodable` → JSON-encoded, `application/json`
    static func converting<E: Encodable>(_ value: E) throws -> Part {
        if let part = value as? Part {
            return part
        }

        if let string = value as? String {
            return Part(data: Data(string.utf8))
        }

        if let data = value as? Data {
            return Part(data: data, mimeType: "application/octet-stream")
        }

        if let scalar = value as? any LosslessStringConvertible {
            return Part(data: Data(scalar.description.utf8))
        }

        do {
            return Part(data: try JSONEncoder().encode(value), mimeType: "application/json")
        } catch {
            throw PapyrusError("Unable to convert a multipart field of type \(E.self) to a Part; JSON encoding failed: \(error)")
        }
    }
}
