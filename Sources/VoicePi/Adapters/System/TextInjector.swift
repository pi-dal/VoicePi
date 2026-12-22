import AppKit
import Carbon
import Foundation
import OSLog

struct InputSourceSnapshot {
    let source: TISInputSource
    let sourceID: String?
    let languages: [String]
    let category: String?
    let isCJK: Bool
}

struct TextInjectionRecord: Equatable {
    let text: String
    let injectedAt: Date
}

enum TextInjectorError: LocalizedError {
    case clipboardUnavailable
    case eventSourceUnavailable
    case asciiInputSourceUnavailable
    case inputSourceSwitchFailed
    case restoreInputSourceFailed

    var errorDescription: String? {
        switch self {
        case .clipboardUnavailable:
            return "The system pasteboard is unavailable."
        case .eventSourceUnavailable:
            return "Unable to create a keyboard event source."
        case .asciiInputSourceUnavailable:
            return "Unable to find an ASCII keyboard input source."
        case .inputSourceSwitchFailed:
            return "Unable to switch to an ASCII input source before pasting."
        case .restoreInputSourceFailed:
            return "Unable to restore the previous input source after pasting."
        }
    }
}

@MainActor
final class TextInjector {
    static let shared = TextInjector()

    private let pasteboard = NSPasteboard.general
    private let timing: TextInjectionTiming
    private let logger: Logger
    private var pendingRestoreTask: Task<Void, Never>?
    private var preservedOriginalPasteboard: PasteboardSnapshot?
    private var pendingExpectedChangeCount: Int?
    private var cachedASCIIInputSource: TISInputSource?
    private var cachedPrivateEventSource: CGEventSource?
    nonisolated(unsafe) private var inputSourceObserver: NSObjectProtocol?

    init(
        timing: TextInjectionTiming = .default,
        logger: Logger = Logger(subsystem: "VoicePi", category: "TextInjection")
    ) {
        self.timing = timing
        self.logger = logger
        self.inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cachedASCIIInputSource = nil
            }
        }
    }

    deinit {
        if let observer = inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    nonisolated static func performOnMainThread<T: Sendable>(
        _ operation: @MainActor @Sendable () throws -> T
    ) async throws -> T {
        try await MainActor.run {
            try operation()
        }
    }

    nonisolated static func shouldPostReturnKey(
        pressReturnAfterPaste: Bool,
        expectedApplicationPID: pid_t?,
        currentApplicationPID: pid_t?,
        isSecureEventInputEnabled: Bool
    ) -> Bool {
        guard pressReturnAfterPaste, !isSecureEventInputEnabled else {
            return false
        }
        if let expectedApplicationPID, let currentApplicationPID {
            return expectedApplicationPID == currentApplicationPID
        }
        return true
    }

    func inject(text: String) async throws {
        _ = try await injectAndRecord(text: text)
    }

    func injectAndRecord(
        text: String,
        pressReturnAfterPaste: Bool = false,
        expectedApplicationPID: pid_t? = nil,
        now: @autoclosure () -> Date = Date()
    ) async throws -> TextInjectionRecord {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else {
            return TextInjectionRecord(text: "", injectedAt: now())
        }

        try await performInjection(
            text: text,
            pressReturnAfterPaste: pressReturnAfterPaste,
            expectedApplicationPID: expectedApplicationPID
        )
        return TextInjectionRecord(text: trimmed, injectedAt: now())
    }

    private func performInjection(
        text: String,
        pressReturnAfterPaste: Bool,
        expectedApplicationPID: pid_t?
    ) async throws {
        let originalPasteboard = beginPasteboardSession()
        let originalInputSource = currentInputSourceSnapshot()

        let plan = TextInjectionExecutionPlan.make(
            needsInputSourceSwitch: originalInputSource?.isCJK == true,
            timing: timing
        )
        var didSwitchToASCII = false
        var didRestoreInputSource = false
        var injectedClipboardChangeCount: Int?

        do {
            if plan.needsInputSourceSwitch {
                _ = try switchToASCIIInputSource()
                didSwitchToASCII = true
                try await Task.sleep(for: plan.timing.inputSourceSwitchSettleDelay)
            }

            try setClipboard(text: text)
            let changeCount = pasteboard.changeCount
            injectedClipboardChangeCount = changeCount
            try await Task.sleep(for: plan.timing.clipboardSettleDelay)

            try await simulateCommandV(keyPressInterval: plan.timing.keyPressInterval)
            try await Task.sleep(for: plan.timing.postPasteSettleDelay)

            if pressReturnAfterPaste {
                // Give Electron/web apps time to commit pasted content before pressing Return,
                // and re-check frontmost app & secure input so Return never hits a different window.
                try await Task.sleep(for: .milliseconds(50))
                let currentPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
                if Self.shouldPostReturnKey(
                    pressReturnAfterPaste: true,
                    expectedApplicationPID: expectedApplicationPID,
                    currentApplicationPID: currentPID,
                    isSecureEventInputEnabled: IsSecureEventInputEnabled()
                ) {
                    try await simulateReturnKey(keyPressInterval: plan.timing.keyPressInterval)
                }
            }

            if didSwitchToASCII {
                try await Task.sleep(for: plan.timing.restoreInputSourceSettleDelay)
                try restoreInputSource(originalInputSource)
                didRestoreInputSource = true
            }

            schedulePasteboardRestore(
                originalPasteboard,
                expectedInjectedChangeCount: changeCount,
                after: remainingClipboardRestoreDelay()
            )
        } catch {
            if let changeCount = injectedClipboardChangeCount {
                restorePasteboardSnapshotIfSafe(
                    originalPasteboard,
                    expectedInjectedChangeCount: changeCount
                )
            } else {
                preservedOriginalPasteboard = nil
            }

            if didSwitchToASCII && !didRestoreInputSource {
                _ = try? restoreInputSource(originalInputSource)
            }

            logger.error("paste_injection_failed reason=\(error.localizedDescription, privacy: .private)")

            throw error
        }
    }

    // MARK: - Pasteboard

    private func beginPasteboardSession() -> PasteboardSnapshot {
        pendingRestoreTask?.cancel()
        pendingRestoreTask = nil

        let snapshot: PasteboardSnapshot
        if let preserved = preservedOriginalPasteboard,
           let expectedChangeCount = pendingExpectedChangeCount,
           PasteboardRestoreDecision.shouldRestore(
               expectedInjectedChangeCount: expectedChangeCount,
               currentChangeCount: pasteboard.changeCount
           ) {
            snapshot = preserved
        } else {
            snapshot = PasteboardSnapshot.capture(from: pasteboard)
        }

        pendingExpectedChangeCount = nil
        preservedOriginalPasteboard = snapshot
        return snapshot
    }

    private func schedulePasteboardRestore(
        _ snapshot: PasteboardSnapshot,
        expectedInjectedChangeCount: Int,
        after delay: Duration
    ) {
        let delayMilliseconds = delay.wholeMilliseconds
        logger.debug(
            "pasteboard_restore_scheduled delay_ms=\(delayMilliseconds) expected_change_count=\(expectedInjectedChangeCount)"
        )

        pendingExpectedChangeCount = expectedInjectedChangeCount
        pendingRestoreTask?.cancel()
        pendingRestoreTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if delayMilliseconds > 0 {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            self.pendingRestoreTask = nil
            self.pendingExpectedChangeCount = nil
            self.restorePasteboardSnapshotIfSafe(
                snapshot,
                expectedInjectedChangeCount: expectedInjectedChangeCount
            )
        }
    }

    private func restorePasteboardSnapshotIfSafe(
        _ snapshot: PasteboardSnapshot,
        expectedInjectedChangeCount: Int
    ) {
        preservedOriginalPasteboard = nil
        let currentChangeCount = pasteboard.changeCount
        guard PasteboardRestoreDecision.shouldRestore(
            expectedInjectedChangeCount: expectedInjectedChangeCount,
            currentChangeCount: currentChangeCount
        ) else {
            logger.debug(
                "pasteboard_restore_skipped expected_change_count=\(expectedInjectedChangeCount) current_change_count=\(currentChangeCount)"
            )
            return
        }

        snapshot.restore(to: pasteboard)
        logger.debug(
            "pasteboard_restore_completed expected_change_count=\(expectedInjectedChangeCount)"
        )
    }

    private func setClipboard(text: String) throws {
        guard PasteboardSnapshot.setTransientString(text, on: pasteboard) else {
            throw TextInjectorError.clipboardUnavailable
        }
    }

    // MARK: - Input Source

    private func remainingClipboardRestoreDelay() -> Duration {
        let remainingMilliseconds = max(
            0,
            timing.clipboardRestoreDelay.wholeMilliseconds
                - timing.postPasteSettleDelay.wholeMilliseconds
        )
        return .milliseconds(remainingMilliseconds)
    }

    private func currentInputSourceSnapshot() -> InputSourceSnapshot? {
        guard let unmanagedSource = TISCopyCurrentKeyboardInputSource() else {
            return nil
        }

        let source = unmanagedSource.takeRetainedValue()
        let languages = propertyStrings(for: source, key: kTISPropertyInputSourceLanguages)
        if TextInjectorSupport.isLikelyCJKInputSource(id: nil, languages: languages, category: nil) {
            return InputSourceSnapshot(
                source: source,
                sourceID: nil,
                languages: languages,
                category: nil,
                isCJK: true
            )
        }
        let sourceID = propertyString(for: source, key: kTISPropertyInputSourceID)
        if TextInjectorSupport.isLikelyCJKInputSource(id: sourceID, languages: [], category: nil) {
            return InputSourceSnapshot(
                source: source,
                sourceID: sourceID,
                languages: languages,
                category: nil,
                isCJK: true
            )
        }
        let category = propertyString(for: source, key: kTISPropertyInputSourceCategory)

        return InputSourceSnapshot(
            source: source,
            sourceID: sourceID,
            languages: languages,
            category: category,
            isCJK: TextInjectorSupport.isLikelyCJKInputSource(
                id: sourceID,
                languages: languages,
                category: category
            )
        )
    }

    private func switchToASCIIInputSource() throws -> Bool {
        let usedCache = cachedASCIIInputSource != nil
        let asciiSource = try findASCIIInputSource()
        let status = TISSelectInputSource(asciiSource)

        if status == noErr {
            return true
        }

        if usedCache {
            cachedASCIIInputSource = nil
            let refreshedSource = try findASCIIInputSource()
            if TISSelectInputSource(refreshedSource) == noErr {
                return true
            }
        }

        throw TextInjectorError.inputSourceSwitchFailed
    }

    @discardableResult
    private func restoreInputSource(_ snapshot: InputSourceSnapshot?) throws -> Bool {
        guard let snapshot else { return false }

        let status = TISSelectInputSource(snapshot.source)
        guard status == noErr else {
            throw TextInjectorError.restoreInputSourceFailed
        }

        return true
    }

    private func findASCIIInputSource() throws -> TISInputSource {
        if let cachedASCIIInputSource {
            return cachedASCIIInputSource
        }

        if let unmanagedDefaultASCII = TISCopyCurrentASCIICapableKeyboardInputSource() {
            let source = unmanagedDefaultASCII.takeRetainedValue()
            let sourceID = propertyString(for: source, key: kTISPropertyInputSourceID)
            let languages = propertyStrings(for: source, key: kTISPropertyInputSourceLanguages)
            let category = propertyString(for: source, key: kTISPropertyInputSourceCategory)
            let isSelectable = propertyBool(for: source, key: kTISPropertyInputSourceIsSelectCapable)
            if isSelectable && !TextInjectorSupport.isLikelyCJKInputSource(
                id: sourceID,
                languages: languages,
                category: category
            ) {
                cachedASCIIInputSource = source
                return source
            }
        }

        let preferredIDs = [
            "com.apple.keylayout.ABC",
            "com.apple.keylayout.US"
        ]

        for sourceID in preferredIDs {
            if let source = findInputSource(byID: sourceID) {
                cachedASCIIInputSource = source
                return source
            }
        }

        guard let keyboardCategory = kTISCategoryKeyboardInputSource else {
            throw TextInjectorError.asciiInputSourceUnavailable
        }

        let filter = [
            kTISPropertyInputSourceCategory as String: keyboardCategory,
            kTISPropertyInputSourceIsSelectCapable as String: true
        ] as CFDictionary

        guard
            let unmanagedList = TISCreateInputSourceList(filter, false),
            let sources = unmanagedList.takeRetainedValue() as? [TISInputSource]
        else {
            throw TextInjectorError.asciiInputSourceUnavailable
        }

        if let source = sources.first(where: { source in
            let sourceID = propertyString(for: source, key: kTISPropertyInputSourceID)
            let languages = propertyStrings(for: source, key: kTISPropertyInputSourceLanguages)
            let category = propertyString(for: source, key: kTISPropertyInputSourceCategory)
            let isASCII = propertyBool(for: source, key: kTISPropertyInputSourceIsASCIICapable)

            return isASCII && !TextInjectorSupport.isLikelyCJKInputSource(
                id: sourceID,
                languages: languages,
                category: category
            )
        }) {
            cachedASCIIInputSource = source
            return source
        }

        throw TextInjectorError.asciiInputSourceUnavailable
    }

    private func findInputSource(byID sourceID: String) -> TISInputSource? {
        let filter = [
            kTISPropertyInputSourceID as String: sourceID,
            kTISPropertyInputSourceIsSelectCapable as String: true
        ] as CFDictionary

        guard
            let unmanagedList = TISCreateInputSourceList(filter, false),
            let sources = unmanagedList.takeRetainedValue() as? [TISInputSource]
        else {
            return nil
        }

        return sources.first
    }

    private func propertyString(for source: TISInputSource, key: CFString) -> String? {
        guard let value = TISGetInputSourceProperty(source, key) else {
            return nil
        }

        return Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue() as? String
    }

    private func propertyStrings(for source: TISInputSource, key: CFString) -> [String] {
        guard let value = TISGetInputSourceProperty(source, key) else {
            return []
        }

        return (Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue() as? [String]) ?? []
    }

    private func propertyBool(for source: TISInputSource, key: CFString) -> Bool {
        guard let value = TISGetInputSourceProperty(source, key) else {
            return false
        }

        if let boolValue = Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue() as? Bool {
            return boolValue
        }

        return false
    }

    // MARK: - Keyboard Events

    private func makePrivateEventSource() throws -> CGEventSource {
        if let cachedPrivateEventSource {
            return cachedPrivateEventSource
        }
        guard let source = CGEventSource(stateID: .privateState) else {
            throw TextInjectorError.eventSourceUnavailable
        }

        source.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        cachedPrivateEventSource = source
        return source
    }

    private func simulateCommandV(keyPressInterval: Duration) async throws {
        let source = try makePrivateEventSource()

        let commandKeyCode = CGKeyCode(kVK_Command)
        let pasteKeyCode = CGKeyCode(kVK_ANSI_V)

        guard
            let commandDown = CGEvent(keyboardEventSource: source, virtualKey: commandKeyCode, keyDown: true),
            let pasteDown = CGEvent(keyboardEventSource: source, virtualKey: pasteKeyCode, keyDown: true),
            let pasteUp = CGEvent(keyboardEventSource: source, virtualKey: pasteKeyCode, keyDown: false),
            let commandUp = CGEvent(keyboardEventSource: source, virtualKey: commandKeyCode, keyDown: false)
        else {
            throw TextInjectorError.eventSourceUnavailable
        }

        commandDown.flags = .maskCommand
        pasteDown.flags = .maskCommand
        pasteUp.flags = .maskCommand
        commandUp.flags = []

        commandDown.post(tap: .cgSessionEventTap)
        pasteDown.post(tap: .cgSessionEventTap)
        try await Task.sleep(for: keyPressInterval)
        pasteUp.post(tap: .cgSessionEventTap)
        commandUp.post(tap: .cgSessionEventTap)
    }

    private func simulateReturnKey(keyPressInterval: Duration) async throws {
        let source = try makePrivateEventSource()
        let returnKeyCode = CGKeyCode(kVK_Return)

        guard
            let returnDown = CGEvent(keyboardEventSource: source, virtualKey: returnKeyCode, keyDown: true),
            let returnUp = CGEvent(keyboardEventSource: source, virtualKey: returnKeyCode, keyDown: false)
        else {
            throw TextInjectorError.eventSourceUnavailable
        }

        returnDown.flags = []
        returnUp.flags = []
        returnDown.post(tap: .cgSessionEventTap)
        try await Task.sleep(for: keyPressInterval)
        returnUp.post(tap: .cgSessionEventTap)
    }
}
