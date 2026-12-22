import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import VoicePi

struct ShortcutErgonomicsAndWatchdogTests {
    // MARK: - ActivationTriggerStateMachine

    @Test
    func tapModeStartsWhenIdleStopsWhenActiveAndIgnoresRelease() {
        var machine = ActivationTriggerStateMachine(mode: .tap)

        #expect(machine.handlePress(isSessionActive: false, now: 10.0) == .start)
        #expect(machine.handleRelease(isSessionActive: true, now: 10.05) == .none)
        #expect(machine.handlePress(isSessionActive: true, now: 12.0) == .stop)
        #expect(machine.handleRelease(isSessionActive: false, now: 12.05) == .none)
    }

    @Test
    func holdModeDiscardsShortMisfireAndStopsNormalHold() {
        var machine = ActivationTriggerStateMachine(mode: .hold)

        // Short press (< 200 ms) discards listening session as misfire.
        #expect(machine.handlePress(isSessionActive: false, now: 1.00) == .start)
        #expect(machine.handleRelease(isSessionActive: true, now: 1.12) == .discardListening)

        // Normal hold (>= 200 ms) stops and submits transcript.
        #expect(machine.handlePress(isSessionActive: false, now: 2.00) == .start)
        #expect(machine.handleRelease(isSessionActive: true, now: 2.35) == .stop)
    }

    @Test
    func holdModeChordInterruptDiscardsOnlyWhileListeningAndSuppressesRelease() {
        var machine = ActivationTriggerStateMachine(mode: .hold)

        #expect(machine.handlePress(isSessionActive: false, now: 1.00) == .start)
        #expect(machine.handleChordInterrupt(isSessionActive: true) == .discardListening)
        // Releasing after chord discard does not trigger stop.
        #expect(machine.handleRelease(isSessionActive: false, now: 1.40) == .none)
    }

    @Test
    func doubleTapModeStartsOnQuickSecondTapAndRejectsSlowOrLongHolds() {
        var machine = ActivationTriggerStateMachine(mode: .doubleTap)

        // First tap
        #expect(machine.handlePress(isSessionActive: false, now: 1.00) == .none)
        #expect(machine.handleRelease(isSessionActive: false, now: 1.08) == .none)
        // Second tap within 350 ms window
        #expect(machine.handlePress(isSessionActive: false, now: 1.25) == .none)
        #expect(machine.handleRelease(isSessionActive: false, now: 1.32) == .start)

        // Single tap stops active session
        #expect(machine.handlePress(isSessionActive: true, now: 5.00) == .stop)
        #expect(machine.handleRelease(isSessionActive: false, now: 5.06) == .none)

        // Gap > 350 ms does not start
        #expect(machine.handlePress(isSessionActive: false, now: 10.00) == .none)
        #expect(machine.handleRelease(isSessionActive: false, now: 10.08) == .none)
        #expect(machine.handlePress(isSessionActive: false, now: 10.60) == .none)
        #expect(machine.handleRelease(isSessionActive: false, now: 10.66) == .none)

        // Long first hold (> 400 ms) does not count as first tap
        #expect(machine.handlePress(isSessionActive: false, now: 20.00) == .none)
        #expect(machine.handleRelease(isSessionActive: false, now: 20.55) == .none)
        #expect(machine.handlePress(isSessionActive: false, now: 20.65) == .none)
        #expect(machine.handleRelease(isSessionActive: false, now: 20.72) == .none)
    }

    // MARK: - Zero-permission bare Escape cancel

    @Test
    @MainActor
    func bareEscapeCancelShortcutUsesRegisteredHotkeyWithoutPermissions() {
        let escape = ActivationShortcut(keyCodes: [UInt16(kVK_Escape)], modifierFlagsRawValue: 0)
        #expect(escape.isBareEscapeShortcut)
        #expect(escape.isCancelRegisteredHotkeyCompatible)
        #expect(escape.requiresInputMonitoringAsCancelShortcut == false)
        // Still blocked as a permanent global activation shortcut without modifiers.
        #expect(escape.isRegisteredHotkeyCompatible == false)

        #expect(
            AppController.escapeCancelMonitorPlan(
                inputMonitoringState: .denied,
                accessibilityState: .denied
            ) == AppController.HotkeyMonitorPlan(strategy: .registeredHotkey, statusMessage: nil)
        )
        #expect(
            AppController.cancelShortcutMonitorPlan(
                shortcut: escape,
                inputMonitoringState: .unknown,
                accessibilityState: .unknown
            ) == AppController.HotkeyMonitorPlan(strategy: .registeredHotkey, statusMessage: nil)
        )
        #expect(
            AppController.shortcutsRequireInputMonitoring(
                activationShortcut: .default,
                modeCycleShortcut: .init(keyCodes: [], modifierFlagsRawValue: 0),
                processorShortcut: .init(keyCodes: [], modifierFlagsRawValue: 0),
                cancelShortcut: escape
            ) == false
        )
    }

    @Test
    @MainActor
    func registeredHotkeyMonitorAllowsBareEscapeOnlyWhenOptedIn() {
        let escape = ActivationShortcut(keyCodes: [UInt16(kVK_Escape)], modifierFlagsRawValue: 0)
        let standardMonitor = RegisteredHotkeyMonitor(allowBareEscape: false)
        standardMonitor.shortcut = escape
        #expect(standardMonitor.canRegisterCurrentShortcut == false)

        let cancelMonitor = RegisteredHotkeyMonitor(allowBareEscape: true)
        cancelMonitor.shortcut = escape
        #expect(cancelMonitor.canRegisterCurrentShortcut)
    }

    // MARK: - ShortcutMonitor Watchdog Decision

    @Test
    func tapHealthWatchdogWaitsDuringSecureInputAndRecoversAfterwards() {
        #expect(
            ShortcutMonitor.evaluateTapHealth(
                isTapEnabled: true,
                isSecureEventInputEnabled: false,
                consecutiveFailures: 0
            ) == .healthy
        )
        #expect(
            ShortcutMonitor.evaluateTapHealth(
                isTapEnabled: false,
                isSecureEventInputEnabled: true,
                consecutiveFailures: 0
            ) == .waitingForSecureInput
        )
        #expect(
            ShortcutMonitor.evaluateTapHealth(
                isTapEnabled: false,
                isSecureEventInputEnabled: false,
                consecutiveFailures: 0
            ) == .reenable
        )
        #expect(
            ShortcutMonitor.evaluateTapHealth(
                isTapEnabled: false,
                isSecureEventInputEnabled: false,
                consecutiveFailures: 2
            ) == .recreate
        )
    }
}
