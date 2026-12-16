import AppKit
import ApplicationServices

struct ShortcutRecorderResult {
    let previewShortcut: ActivationShortcut?
    let committedShortcut: ActivationShortcut?
}

struct ShortcutRecorderState {
    private var currentModifiers: NSEvent.ModifierFlags = []
    private var pressedKeyCodes: [UInt16] = []
    private var lastObservedShortcut: ActivationShortcut?

    mutating func handleFlagsChanged(_ flags: NSEvent.ModifierFlags) -> ShortcutRecorderResult {
        currentModifiers = normalizedModifiers(from: flags)

        if pressedKeyCodes.isEmpty {
            if currentModifiers.isEmpty {
                if let lastObservedShortcut, lastObservedShortcut.isModifierOnly {
                    reset()
                    return ShortcutRecorderResult(previewShortcut: nil, committedShortcut: lastObservedShortcut)
                }

                lastObservedShortcut = nil
                return ShortcutRecorderResult(previewShortcut: nil, committedShortcut: nil)
            }

            let shortcut = currentShortcut()
            if shouldPersistObservedShortcut(shortcut) {
                lastObservedShortcut = shortcut
            }
            return ShortcutRecorderResult(previewShortcut: shortcut, committedShortcut: nil)
        }

        let shortcut = currentShortcut()
        lastObservedShortcut = shortcut
        return ShortcutRecorderResult(previewShortcut: shortcut, committedShortcut: nil)
    }

    mutating func handleKeyDown(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> ShortcutRecorderResult {
        currentModifiers = normalizedModifiers(from: modifiers)

        if !pressedKeyCodes.contains(keyCode), pressedKeyCodes.count < 3 {
            pressedKeyCodes.append(keyCode)
        }

        let shortcut = currentShortcut()
        lastObservedShortcut = shortcut.isEmpty ? lastObservedShortcut : shortcut
        return ShortcutRecorderResult(previewShortcut: shortcut.isEmpty ? nil : shortcut, committedShortcut: nil)
    }

    mutating func handleKeyUp(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> ShortcutRecorderResult {
        currentModifiers = normalizedModifiers(from: modifiers)
        pressedKeyCodes.removeAll { $0 == keyCode }

        if pressedKeyCodes.isEmpty {
            let committedShortcut: ActivationShortcut?
            if let lastObservedShortcut,
               !lastObservedShortcut.isModifierOnly,
               !lastObservedShortcut.isBareLetterShortcut {
                committedShortcut = lastObservedShortcut
            } else {
                committedShortcut = nil
            }
            reset()
            return ShortcutRecorderResult(previewShortcut: nil, committedShortcut: committedShortcut)
        }

        let shortcut = currentShortcut()
        return ShortcutRecorderResult(previewShortcut: shortcut, committedShortcut: nil)
    }

    mutating func reset() {
        currentModifiers = []
        pressedKeyCodes = []
        lastObservedShortcut = nil
    }

    private func currentShortcut() -> ActivationShortcut {
        ActivationShortcut(
            keyCodes: pressedKeyCodes,
            modifierFlagsRawValue: currentModifiers.rawValue
        )
    }

    private func shouldPersistObservedShortcut(_ shortcut: ActivationShortcut) -> Bool {
        guard let lastObservedShortcut else {
            return true
        }

        guard shortcut.isModifierOnly, lastObservedShortcut.isModifierOnly else {
            return true
        }

        return shortcut.modifierFlags.isSuperset(of: lastObservedShortcut.modifierFlags)
    }

    private func normalizedModifiers(from flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags.intersection([.command, .option, .control, .shift, .capsLock, .function])
    }
}

struct ShortcutMonitorResult {
    let didPress: Bool
    let didRelease: Bool
}

struct ModeCycleSessionResult {
    let shouldAdvance: Bool
    let shouldContinue: Bool
}

struct ModeCycleSessionState {
    enum Phase {
        case waitingForPrimaryRelease
        case waitingForPrimaryPress
    }

    let shortcut: ActivationShortcut
    private(set) var phase: Phase = .waitingForPrimaryRelease

    mutating func update(
        isPrimaryKeyPressed: Bool,
        areRequiredModifiersHeld: Bool
    ) -> ModeCycleSessionResult {
        guard areRequiredModifiersHeld else {
            return ModeCycleSessionResult(shouldAdvance: false, shouldContinue: false)
        }

        switch phase {
        case .waitingForPrimaryRelease:
            if !isPrimaryKeyPressed {
                phase = .waitingForPrimaryPress
            }
            return ModeCycleSessionResult(shouldAdvance: false, shouldContinue: true)
        case .waitingForPrimaryPress:
            if isPrimaryKeyPressed {
                phase = .waitingForPrimaryRelease
                return ModeCycleSessionResult(shouldAdvance: true, shouldContinue: true)
            }
            return ModeCycleSessionResult(shouldAdvance: false, shouldContinue: true)
        }
    }
}

struct ShortcutMonitorState {
    var shortcut: ActivationShortcut {
        didSet {
            guard oldValue != shortcut else { return }
            rebuildExpectedKeySlots(from: shortcut.keyCodes)
            cachedExpectedCGFlags = ShortcutEventSuppression.expectedFlags(for: shortcut)
        }
    }

    // ActivationShortcut caps keyCodes at <= 3; inline slots + 3-bit masks avoid heap Set + SipHash on every keystroke.
    private var keySlot0: UInt16 = 0
    private var keySlot1: UInt16 = 0
    private var keySlot2: UInt16 = 0
    private var expectedKeyMask: UInt8 = 0
    private var pressedKeyMask: UInt8 = 0
    private var cachedExpectedCGFlags: CGEventFlags
    private var currentFlags: CGEventFlags = []
    private var isShortcutActive = false

    init(shortcut: ActivationShortcut) {
        self.shortcut = shortcut
        self.cachedExpectedCGFlags = ShortcutEventSuppression.expectedFlags(for: shortcut)
        rebuildExpectedKeySlots(from: shortcut.keyCodes)
    }

    @inline(__always)
    func expectsKeyCode(_ keyCode: UInt16) -> Bool {
        keyBit(for: keyCode) != 0
    }

    mutating func handleFlagsChanged(flags: CGEventFlags) -> ShortcutMonitorResult {
        currentFlags = flags
        return updateActivationState()
    }

    mutating func handleKeyDown(_ keyCode: UInt16, flags: CGEventFlags) -> ShortcutMonitorResult {
        currentFlags = flags

        let bit = keyBit(for: keyCode)
        if bit != 0 {
            pressedKeyMask |= bit
        }

        return updateActivationState()
    }

    mutating func handleKeyUp(_ keyCode: UInt16, flags: CGEventFlags) -> ShortcutMonitorResult {
        currentFlags = flags

        let bit = keyBit(for: keyCode)
        if bit != 0 {
            pressedKeyMask &= ~bit
        }

        return updateActivationState()
    }

    mutating func reset() {
        currentFlags = []
        pressedKeyMask = 0
        isShortcutActive = false
    }

    private mutating func rebuildExpectedKeySlots(from keyCodes: [UInt16]) {
        keySlot0 = 0
        keySlot1 = 0
        keySlot2 = 0
        var count = 0
        for code in keyCodes {
            if count == 0 {
                keySlot0 = code
                count = 1
            } else if count == 1 {
                if code != keySlot0 {
                    keySlot1 = code
                    count = 2
                }
            } else if count == 2 {
                if code != keySlot0 && code != keySlot1 {
                    keySlot2 = code
                    count = 3
                }
            } else {
                break
            }
        }
        expectedKeyMask = UInt8((1 << count) - 1)
        pressedKeyMask &= expectedKeyMask
    }

    @inline(__always)
    private func keyBit(for keyCode: UInt16) -> UInt8 {
        if expectedKeyMask == 0 { return 0 }
        if keyCode == keySlot0 { return 0x01 }
        if (expectedKeyMask & 0x02) != 0 && keyCode == keySlot1 { return 0x02 }
        if (expectedKeyMask & 0x04) != 0 && keyCode == keySlot2 { return 0x04 }
        return 0
    }

    private mutating func updateActivationState() -> ShortcutMonitorResult {
        let matches = matchesCurrentState()

        if matches && !isShortcutActive {
            isShortcutActive = true
            return ShortcutMonitorResult(didPress: true, didRelease: false)
        }

        if !matches && isShortcutActive {
            isShortcutActive = false
            return ShortcutMonitorResult(didPress: false, didRelease: true)
        }

        return ShortcutMonitorResult(didPress: false, didRelease: false)
    }

    @inline(__always)
    private func matchesCurrentState() -> Bool {
        pressedKeyMask == expectedKeyMask
            && ShortcutEventSuppression.normalizedFlags(currentFlags) == cachedExpectedCGFlags
    }
}
