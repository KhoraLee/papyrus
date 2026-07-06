//===----------------------------------------------------------------------===//
//
// This source file is part of the Hummingbird server framework project
//
// Copyright (c) 2021-2021 the Hummingbird authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See hummingbird/CONTRIBUTORS.txt for the list of Hummingbird authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import Foundation

internal enum URLEncodedForm {
    /// CodingKey used by URLEncodedFormEncoder and URLEncodedFormDecoder
    struct Key: CodingKey {
        var stringValue: String
        var intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }

        init?(intValue: Int) {
            self.stringValue = "\(intValue)"
            self.intValue = intValue
        }

        init(stringValue: String, intValue: Int?) {
            self.stringValue = stringValue
            self.intValue = intValue
        }

        init(index: Int) {
            self.stringValue = "\(index)"
            self.intValue = index
        }

        fileprivate static let `super` = Key(stringValue: "super")!
    }

    /// ASCII characters that will not be percent encoded in URL encoded form data
    static let unreservedCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")

    @available(macOS 10.12, iOS 10.0, watchOS 3.0, tvOS 10.0, *)
    /// ISO8601 data formatter used throughout URL encoded form code
    static let iso8601Formatter: LockedISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = .withInternetDateTime
        return LockedISO8601DateFormatter(formatter)
    }()
}

/// An `ISO8601DateFormatter` whose every use is serialized behind an `NSLock`.
///
/// Safety: `ISO8601DateFormatter` cannot be assumed thread-safe across all
/// supported platforms. The Darwin SDK header is sendability-audited but does
/// not mark `NSISO8601DateFormatter` as Sendable, and swift-corelibs-foundation
/// (Linux) lazily creates an internal `CFDateFormatter` on first use with no
/// synchronization and explicitly marks the class's `Sendable` conformance
/// unavailable (`@available(*, unavailable) extension ISO8601DateFormatter:
/// @unchecked Sendable`). Because Linux thread-safety is therefore not
/// guaranteed, the lock is kept rather than sharing the formatter directly.
/// The `@unchecked Sendable` here is sound because the formatter never escapes
/// this box and both entry points hold the lock for the duration of the call.
@available(macOS 10.12, iOS 10.0, watchOS 3.0, tvOS 10.0, *)
internal final class LockedISO8601DateFormatter: @unchecked Sendable {
    private let formatter: ISO8601DateFormatter
    private let lock = NSLock()

    init(_ formatter: ISO8601DateFormatter) {
        self.formatter = formatter
    }

    func string(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter.string(from: date)
    }

    func date(from string: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return formatter.date(from: string)
    }
}
