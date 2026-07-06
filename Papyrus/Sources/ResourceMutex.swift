//
//  ResourceMutex.swift
//
//
//  Created by Kevin Pittevils on 11/07/2024.
//

import Foundation

/// Serializes all access to a mutable resource behind an `NSLock`.
///
/// `NSLock` is used because it is available on the package's platform floor
/// (iOS 13 / macOS 10.15) as well as Linux; `Synchronization.Mutex` requires
/// iOS 18 / macOS 15 and `OSAllocatedUnfairLock` requires iOS 16 and is
/// Apple-only. Critical sections here are short and never suspend, so a
/// blocking lock is appropriate.
///
/// Note: Can be replaced with the Synchronization framework's `Mutex` once
/// the minimum deployment target is iOS 18 / macOS 15.
public final class ResourceMutex<R> {
    private var resource: R
    private let lock = NSLock()

    public init(resource: R) {
        self.resource = resource
    }

    public func withLock<T>(method: (inout R) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return method(&resource)
    }

    public func withLock<T>(method: (inout R) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        return try method(&resource)
    }
}

/// Safety: every access to `resource` is serialized by `lock`, so sharing a
/// `ResourceMutex` across concurrency domains cannot race — provided the
/// protected value itself may safely move between domains. Scoping the
/// `@unchecked` conformance with `R: Sendable` lets the compiler verify that
/// part of the chain: `ResourceMutex<SomeNonSendableType>` is correctly
/// diagnosed as non-Sendable instead of being silently laundered.
extension ResourceMutex: @unchecked Sendable where R: Sendable {}
