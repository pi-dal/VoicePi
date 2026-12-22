import AppKit
import ApplicationServices
import Foundation
import VoicePiCore

/// Captures focused window text and dictionary hotwords concurrently with recording startup.
///
/// Design invariants:
/// - Runs under a strict wall-clock budget (default 150 ms) with an 80 ms per-call AX timeout so a
///   hung target app can never stall recording.
/// - Never reads anything when a secure/password field (`AXSecureTextField`) is focused, and skips
///   secure fields during window traversal.
/// - Proactively enables `AXManualAccessibility` when Electron apps activate (detected via bundled
///   `Electron Framework.framework`) so their AX tree is ready before dictation begins.
enum ASRContextCapture {
    static let defaultTextTimeoutSeconds: TimeInterval = 0.15
    static let defaultBeforeChars = 300
    static let defaultAfterChars = 100
    static let defaultMaxWindowDepth = 6
    static let defaultMaxWindowNodes = 120
    static let axMessagingTimeoutSeconds: Float = 0.08

    private static let electronCacheLock = NSLock()
    nonisolated(unsafe) private static var electronBundleCache: [String: Bool] = [:]
    nonisolated(unsafe) private static var activationObserver: NSObjectProtocol?

    static func isSecureElement(role: String?, subrole: String?) -> Bool {
        let secure = kAXSecureTextFieldSubrole as String
        return subrole == secure || role == secure
    }

    static func isElectronBundle(
        at bundleURL: URL?,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        guard let bundleURL else { return false }
        let frameworkPath = bundleURL
            .appendingPathComponent("Contents/Frameworks/Electron Framework.framework", isDirectory: true)
            .path
        return fileExists(frameworkPath)
    }

    static func isElectronApplication(_ app: NSRunningApplication) -> Bool {
        guard let bundleURL = app.bundleURL else { return false }
        let cacheKey = bundleURL.path
        electronCacheLock.lock()
        if let cached = electronBundleCache[cacheKey] {
            electronCacheLock.unlock()
            return cached
        }
        electronCacheLock.unlock()

        let detected = isElectronBundle(at: bundleURL)
        electronCacheLock.lock()
        electronBundleCache[cacheKey] = detected
        electronCacheLock.unlock()
        return detected
    }

    /// Starts observing app activations so Electron apps build their AX tree ahead of dictation.
    @MainActor
    static func startPreparingElectronApps(shouldPrepare: @escaping @MainActor () -> Bool) {
        guard activationObserver == nil else { return }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in
                guard shouldPrepare(),
                      AXIsProcessTrusted(),
                      let app,
                      isElectronApplication(app)
                else {
                    return
                }
                let pid = app.processIdentifier
                DispatchQueue.global(qos: .utility).async {
                    enableManualAccessibility(pid: pid)
                }
            }
        }
    }

    static func stopPreparingElectronApps() {
        if let observer = activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            activationObserver = nil
        }
    }

    static func extractFocusedContext(
        value: String,
        selectedRange: NSRange?,
        maxBeforeChars: Int = defaultBeforeChars,
        maxAfterChars: Int = defaultAfterChars
    ) -> [String] {
        guard !value.isEmpty else { return [] }
        let nsValue = value as NSString
        var items: [String] = []

        if let range = selectedRange, range.location >= 0, range.location <= nsValue.length {
            let beforeStart = max(0, range.location - maxBeforeChars)
            let before = nsValue
                .substring(with: NSRange(location: beforeStart, length: range.location - beforeStart))
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let selectionLength = min(max(0, range.length), nsValue.length - range.location)
            let selected = selectionLength > 0
                ? nsValue
                    .substring(with: NSRange(location: range.location, length: selectionLength))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                : ""

            let afterStart = min(nsValue.length, range.location + selectionLength)
            let afterLength = min(maxAfterChars, nsValue.length - afterStart)
            let after = afterLength > 0
                ? nsValue
                    .substring(with: NSRange(location: afterStart, length: afterLength))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                : ""

            if !before.isEmpty { items.append(before) }
            if !selected.isEmpty { items.append(selected) }
            if !after.isEmpty { items.append(after) }
            return items
        }

        let tail = String(value.suffix(maxBeforeChars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return tail.isEmpty ? [] : [tail]
    }

    /// Captures hotwords from `dictionaryTerms` and (optionally) frontmost window text within `timeoutSeconds`.
    static func capture(
        frontmostApp: NSRunningApplication?,
        dictionaryTerms: [String],
        includeWindowContext: Bool,
        timeoutSeconds: TimeInterval = defaultTextTimeoutSeconds
    ) async -> ASRCaptureContext {
        let fittedHotwords = ASRTokenEstimator.fitHotwords(dictionaryTerms)
        var context = ASRCaptureContext(hotwords: fittedHotwords.kept)

        guard includeWindowContext,
              let app = frontmostApp,
              AXIsProcessTrusted()
        else {
            return context
        }

        let pid = app.processIdentifier
        let appName = app.localizedName ?? ""
        let isElectron = isElectronApplication(app)

        let capturedTexts = await firstResult(within: timeoutSeconds) {
            let deadline = Date().addingTimeInterval(timeoutSeconds)
            return captureAccessibilityText(
                pid: pid,
                appName: appName,
                isElectron: isElectron,
                deadline: deadline
            )
        }
        context.texts = capturedTexts ?? []
        return context
    }

    /// Runs `operation` detached and resolves with either its value or `nil` when `seconds` elapse.
    /// Does not wait for straggling AX IPC calls that ignore cooperative task cancellation.
    static func firstResult<T: Sendable>(
        within seconds: TimeInterval,
        _ operation: @escaping @Sendable () async -> T
    ) async -> T? {
        await withCheckedContinuation { continuation in
            let gate = OneShotContinuation(continuation)
            Task.detached(priority: .userInitiated) {
                gate.resume(await operation())
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds) {
                gate.resume(nil)
            }
        }
    }

    private static func enableManualAccessibility(pid: pid_t) {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementReader.applyMessagingTimeout(appElement, seconds: axMessagingTimeoutSeconds)
        AXUIElementSetAttributeValue(
            appElement,
            "AXManualAccessibility" as CFString,
            kCFBooleanTrue
        )
    }

    private static func captureAccessibilityText(
        pid: pid_t,
        appName: String,
        isElectron: Bool,
        deadline: Date
    ) -> [String] {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementReader.applyMessagingTimeout(appElement, seconds: axMessagingTimeoutSeconds)
        if isElectron {
            AXUIElementSetAttributeValue(
                appElement,
                "AXManualAccessibility" as CFString,
                kCFBooleanTrue
            )
        }

        var items: [String] = []
        var windowTitle = ""
        let focusedWindow = AXUIElementReader.copyElementAttribute(
            kAXFocusedWindowAttribute as String,
            from: appElement
        )
        if let focusedWindow {
            AXUIElementReader.applyMessagingTimeout(focusedWindow, seconds: axMessagingTimeoutSeconds)
            windowTitle = AXUIElementReader.copyStringAttribute(
                kAXTitleAttribute as String,
                from: focusedWindow
            ) ?? ""
        }

        var capturedFocusedText = false
        if let focused = AXUIElementReader.copyElementAttribute(
            kAXFocusedUIElementAttribute as String,
            from: appElement
        ) {
            AXUIElementReader.applyMessagingTimeout(focused, seconds: axMessagingTimeoutSeconds)
            let attrs = AXUIElementReader.copyMultipleAttributes(
                [
                    kAXRoleAttribute as String,
                    kAXSubroleAttribute as String,
                    kAXValueAttribute as String,
                    kAXSelectedTextRangeAttribute as String
                ],
                from: focused
            )
            let role = AXUIElementReader.stringValue(from: attrs[kAXRoleAttribute as String])
            let subrole = AXUIElementReader.stringValue(from: attrs[kAXSubroleAttribute as String])
            if isSecureElement(role: role, subrole: subrole) {
                return []
            }
            if let value = AXUIElementReader.stringLikeValue(from: attrs[kAXValueAttribute as String]),
               !value.isEmpty {
                let range = AXUIElementReader.rangeValue(from: attrs[kAXSelectedTextRangeAttribute as String])
                let extracted = extractFocusedContext(value: value, selectedRange: range)
                if !extracted.isEmpty {
                    items.append(contentsOf: extracted)
                    capturedFocusedText = true
                }
            }
        }

        if !capturedFocusedText, let focusedWindow {
            let visible = collectVisibleText(root: focusedWindow, deadline: deadline)
            if !visible.isEmpty {
                items.append(visible)
            }
        }

        if !appName.isEmpty || !windowTitle.isEmpty {
            let titleLine = [appName, windowTitle]
                .filter { !$0.isEmpty }
                .joined(separator: " — ")
            if !titleLine.isEmpty {
                items.append(titleLine)
            }
        }

        return ASRTokenEstimator.trimContextItems(items)
    }

    private static func collectVisibleText(root: AXUIElement, deadline: Date) -> String {
        var chunks: [String] = []
        var visited = 0

        func walk(_ element: AXUIElement, depth: Int) {
            guard depth <= defaultMaxWindowDepth,
                  visited < defaultMaxWindowNodes,
                  Date() < deadline
            else {
                return
            }
            visited += 1

            let attrs = AXUIElementReader.copyMultipleAttributes(
                [
                    kAXRoleAttribute as String,
                    kAXSubroleAttribute as String,
                    kAXValueAttribute as String
                ],
                from: element
            )
            let role = AXUIElementReader.stringValue(from: attrs[kAXRoleAttribute as String])
            let subrole = AXUIElementReader.stringValue(from: attrs[kAXSubroleAttribute as String])
            if isSecureElement(role: role, subrole: subrole) {
                return
            }

            if role == (kAXStaticTextRole as String)
                || role == (kAXTextFieldRole as String)
                || role == (kAXTextAreaRole as String),
               let value = AXUIElementReader.stringLikeValue(from: attrs[kAXValueAttribute as String]) {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, trimmed.count <= 200 {
                    chunks.append(trimmed)
                }
            }

            guard depth < defaultMaxWindowDepth,
                  visited < defaultMaxWindowNodes,
                  let children = AXUIElementReader.copyElementArrayAttribute(
                      kAXChildrenAttribute as String,
                      from: element
                  )
            else {
                return
            }

            for child in children where visited < defaultMaxWindowNodes {
                walk(child, depth: depth + 1)
            }
        }

        walk(root, depth: 0)
        return chunks.joined(separator: "\n")
    }
}

private final class OneShotContinuation<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?

    init(_ continuation: CheckedContinuation<T?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T?) {
        lock.lock()
        let active = continuation
        continuation = nil
        lock.unlock()
        active?.resume(returning: value)
    }
}
