import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum ShortcutEventSuppression {
    static func shouldSuppressFlagsChangedEvent(
        suppressesMatchedEvents: Bool,
        shortcut: ActivationShortcut,
        keyCode: CGKeyCode,
        flags: CGEventFlags
    ) -> Bool {
        shouldSuppressFlagsChangedEvent(
            suppressesMatchedEvents: suppressesMatchedEvents,
            shortcut: shortcut,
            expectedFlags: expectedFlags(for: shortcut),
            keyCode: keyCode,
            flags: flags
        )
    }

    @inline(__always)
    static func shouldSuppressFlagsChangedEvent(
        suppressesMatchedEvents: Bool,
        shortcut: ActivationShortcut,
        expectedFlags: CGEventFlags,
        keyCode: CGKeyCode,
        flags: CGEventFlags
    ) -> Bool {
        guard suppressesMatchedEvents else {
            return false
        }

        guard normalizedFlags(flags) == expectedFlags else {
            return false
        }

        return shortcutIncludesModifierKey(shortcut, keyCode: keyCode)
    }

    static func expectedFlags(for shortcut: ActivationShortcut) -> CGEventFlags {
        let modifiers = shortcut.modifierFlags
        var flags: CGEventFlags = []

        if modifiers.contains(.command) {
            flags.insert(.maskCommand)
        }
        if modifiers.contains(.option) {
            flags.insert(.maskAlternate)
        }
        if modifiers.contains(.control) {
            flags.insert(.maskControl)
        }
        if modifiers.contains(.shift) {
            flags.insert(.maskShift)
        }
        if modifiers.contains(.capsLock) {
            flags.insert(.maskAlphaShift)
        }
        if modifiers.contains(.function) {
            flags.insert(.maskSecondaryFn)
        }

        return flags
    }

    static let relevantModifierMask: CGEventFlags = [
        .maskCommand,
        .maskAlternate,
        .maskControl,
        .maskShift,
        .maskAlphaShift,
        .maskSecondaryFn
    ]

    @inline(__always)
    static func normalizedFlags(_ flags: CGEventFlags) -> CGEventFlags {
        flags.intersection(relevantModifierMask)
    }

    private static func shortcutIncludesModifierKey(_ shortcut: ActivationShortcut, keyCode: CGKeyCode) -> Bool {
        let modifiers = shortcut.modifierFlags
        if keyCode == CGKeyCode(kVK_Function) {
            return modifiers.contains(.function)
        }
        if keyCode == CGKeyCode(kVK_Option) || keyCode == CGKeyCode(kVK_RightOption) {
            return modifiers.contains(.option)
        }
        if keyCode == CGKeyCode(kVK_Command) || keyCode == CGKeyCode(kVK_RightCommand) {
            return modifiers.contains(.command)
        }
        if keyCode == CGKeyCode(kVK_Control) || keyCode == CGKeyCode(kVK_RightControl) {
            return modifiers.contains(.control)
        }
        if keyCode == CGKeyCode(kVK_Shift) || keyCode == CGKeyCode(kVK_RightShift) {
            return modifiers.contains(.shift)
        }

        return false
    }
}
