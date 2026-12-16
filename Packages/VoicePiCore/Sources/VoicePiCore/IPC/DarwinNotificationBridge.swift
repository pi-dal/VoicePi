import CoreFoundation
import Foundation
import os

// MARK: - Observation Token

/// Cancellation token for a Darwin notification observer.
///
/// Automatically unregisters from `CFNotificationCenterGetDarwinNotifyCenter()` when
/// `invalidate()` is called or when the token is deallocated.
public final class DarwinNotificationToken: Sendable {
    public let name: String

    private struct State: Sendable {
        var invalidated = false
        var onInvalidate: (@Sendable () -> Void)?
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(name: String, onInvalidate: @escaping @Sendable () -> Void) {
        self.name = name
        self.state = OSAllocatedUnfairLock(
            initialState: State(invalidated: false, onInvalidate: onInvalidate)
        )
    }

    public var isInvalidated: Bool {
        state.withLock { $0.invalidated }
    }

    /// Unregisters the observer immediately. Safe to call more than once.
    public func invalidate() {
        let cleanup: (@Sendable () -> Void)? = state.withLock { current in
            guard !current.invalidated else { return nil }
            current.invalidated = true
            let callback = current.onInvalidate
            current.onInvalidate = nil
            return callback
        }
        cleanup?()
    }

    deinit {
        invalidate()
    }
}

// MARK: - Bridge Protocol

public protocol DarwinNotificationBridging: Sendable {
    func post(_ name: String)
    func observe(_ name: String, handler: @escaping @Sendable () -> Void) -> DarwinNotificationToken
}

// MARK: - Darwin Notification Bridge

/// Lightweight, Swift 6 concurrency-safe wrapper over `CFNotificationCenterGetDarwinNotifyCenter()`.
///
/// C callbacks never dereference the opaque observer pointer directly; instead, each registration
/// stores its `@Sendable` handler in a lock-protected registry keyed by pointer bit pattern,
/// eliminating use-after-free races during teardown.
public final class DarwinNotificationBridge: DarwinNotificationBridging, Sendable {
    public static let shared = DarwinNotificationBridge()

    private final class ObserverAnchor: @unchecked Sendable {}

    private static let handlers = OSAllocatedUnfairLock<[UInt: @Sendable () -> Void]>(initialState: [:])

    public init() {}

    /// Posts a Darwin notification visible to all processes sharing the device.
    public func post(_ name: String) {
        Self.post(name)
    }

    /// Registers a Darwin notification observer and returns an owning token.
    public func observe(
        _ name: String,
        handler: @escaping @Sendable () -> Void
    ) -> DarwinNotificationToken {
        Self.observe(name, handler: handler)
    }

    /// Posts a Darwin notification by name.
    public static func post(_ name: String) {
        guard let center = CFNotificationCenterGetDarwinNotifyCenter() else { return }
        let cfName = CFNotificationName(name as CFString)
        CFNotificationCenterPostNotification(center, cfName, nil, nil, true)
    }

    /// Observes a Darwin notification by name until the returned token is invalidated or released.
    public static func observe(
        _ name: String,
        handler: @escaping @Sendable () -> Void
    ) -> DarwinNotificationToken {
        let anchor = ObserverAnchor()
        let rawPointer = Unmanaged.passUnretained(anchor).toOpaque()
        let key = UInt(bitPattern: rawPointer)

        handlers.withLock { registry in
            registry[key] = handler
        }

        if let center = CFNotificationCenterGetDarwinNotifyCenter() {
            CFNotificationCenterAddObserver(
                center,
                rawPointer,
                darwinNotificationCallback,
                name as CFString,
                nil,
                .deliverImmediately
            )
        }

        return DarwinNotificationToken(name: name) {
            // Remove handler first so any concurrent callback becomes a safe no-op.
            handlers.withLock { registry in
                _ = registry.removeValue(forKey: key)
            }
            if let center = CFNotificationCenterGetDarwinNotifyCenter() {
                let ptr = Unmanaged.passUnretained(anchor).toOpaque()
                CFNotificationCenterRemoveObserver(
                    center,
                    ptr,
                    CFNotificationName(name as CFString),
                    nil
                )
            }
            withExtendedLifetime(anchor) {}
        }
    }

    fileprivate static func dispatchCallback(for observer: UnsafeMutableRawPointer?) {
        guard let observer else { return }
        let key = UInt(bitPattern: observer)
        let handler = handlers.withLock { registry in
            registry[key]
        }
        handler?()
    }
}

private func darwinNotificationCallback(
    _ center: CFNotificationCenter?,
    _ observer: UnsafeMutableRawPointer?,
    _ name: CFNotificationName?,
    _ object: UnsafeRawPointer?,
    _ userInfo: CFDictionary?
) {
    DarwinNotificationBridge.dispatchCallback(for: observer)
}
