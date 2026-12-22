import AppKit
import ApplicationServices
import Carbon.HIToolbox

protocol ShortcutMonitorDelegate: AnyObject {
    func shortcutMonitorDidPress()
    func shortcutMonitorDidRelease()
}

enum ShortcutMonitorMode: Equatable {
    case listenAndSuppress
    case listenOnly
    case suppressOnly

    var tapCreateOptions: CGEventTapOptions {
        switch self {
        case .listenOnly:
            return .listenOnly
        case .listenAndSuppress, .suppressOnly:
            return .defaultTap
        }
    }

    var reportsMatchedEvents: Bool {
        switch self {
        case .listenAndSuppress, .listenOnly:
            return true
        case .suppressOnly:
            return false
        }
    }

    var suppressesMatchedEvents: Bool {
        switch self {
        case .listenAndSuppress, .suppressOnly:
            return true
        case .listenOnly:
            return false
        }
    }
}

final class ShortcutMonitor {
    enum TapHealthAction: Equatable {
        case healthy
        case waitingForSecureInput
        case reenable
        case recreate
    }

    static func evaluateTapHealth(
        isTapEnabled: Bool,
        isSecureEventInputEnabled: Bool,
        consecutiveFailures: Int
    ) -> TapHealthAction {
        if isTapEnabled {
            return .healthy
        }
        if isSecureEventInputEnabled {
            return .waitingForSecureInput
        }
        return consecutiveFailures >= 2 ? .recreate : .reenable
    }

    weak var delegate: ShortcutMonitorDelegate?
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    let mode: ShortcutMonitorMode

    var shortcut: ActivationShortcut = .default {
        didSet {
            guard oldValue != shortcut else { return }
            let maskChanged = oldValue.isModifierOnly != shortcut.isModifierOnly
            monitorState.shortcut = shortcut
            cachedExpectedCGFlags = ShortcutEventSuppression.expectedFlags(for: shortcut)
            resetTrackingState()
            if maskChanged && isMonitoring && eventTap != nil {
                reinstallEventTapForUpdatedMask()
            }
        }
    }

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapWatchdogTimer: Timer?
    private var consecutiveTapRecoveryFailures = 0
    private(set) var isMonitoring = false
    private var currentFlags: CGEventFlags = []
    private var monitorState = ShortcutMonitorState(shortcut: .default)
    private var cachedExpectedCGFlags = ShortcutEventSuppression.expectedFlags(for: .default)
    private let tapBootstrapper: ((ShortcutMonitor) -> Bool)?
    private let tapDisabler: ((ShortcutMonitor) -> Void)?

    /// Modifier-only shortcuts only need `.flagsChanged`, eliminating 85-95% of system-wide keyDown/keyUp wakeups.
    var activeEventMask: CGEventMask {
        let flagsMask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue)
        if shortcut.isModifierOnly {
            return flagsMask
        }
        return flagsMask
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
    }

    init(
        mode: ShortcutMonitorMode = .listenAndSuppress,
        tapBootstrapper: ((ShortcutMonitor) -> Bool)? = nil,
        tapDisabler: ((ShortcutMonitor) -> Void)? = nil
    ) {
        self.mode = mode
        self.tapBootstrapper = tapBootstrapper
        self.tapDisabler = tapDisabler
    }

    var tapCreateOptions: CGEventTapOptions {
        mode.tapCreateOptions
    }

    var reportsMatchedEvents: Bool {
        mode.reportsMatchedEvents
    }

    var suppressesMatchedEvents: Bool {
        mode.suppressesMatchedEvents
    }

    @discardableResult
    func start() -> Bool {
        guard !isMonitoring else { return true }

        let didStart = tapBootstrapper?(self) ?? installEventTap()
        isMonitoring = didStart
        return didStart
    }

    private func installEventTap() -> Bool {
        guard eventTap == nil else { return true }

        let callback: CGEventTapCallBack = { proxy, type, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }

            let monitor = Unmanaged<ShortcutMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            return monitor.handleEvent(proxy: proxy, type: type, event: event)
        }

        let userInfo = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: tapCreateOptions,
            eventsOfInterest: activeEventMask,
            callback: callback,
            userInfo: userInfo
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        eventTap = tap
        runLoopSource = source

        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        CGEvent.tapEnable(tap: tap, enable: true)
        consecutiveTapRecoveryFailures = 0
        startTapWatchdog()
        return true
    }

    private func startTapWatchdog() {
        stopTapWatchdog()
        guard !RuntimeEnvironment.isRunningTests else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.checkTapHealth()
        }
        RunLoop.main.add(timer, forMode: .common)
        tapWatchdogTimer = timer
    }

    private func stopTapWatchdog() {
        tapWatchdogTimer?.invalidate()
        tapWatchdogTimer = nil
    }

    private func checkTapHealth() {
        guard let tap = eventTap else {
            stopTapWatchdog()
            return
        }
        let action = Self.evaluateTapHealth(
            isTapEnabled: CGEvent.tapIsEnabled(tap: tap),
            isSecureEventInputEnabled: IsSecureEventInputEnabled(),
            consecutiveFailures: consecutiveTapRecoveryFailures
        )
        switch action {
        case .healthy:
            consecutiveTapRecoveryFailures = 0
        case .waitingForSecureInput:
            resetTrackingState()
        case .reenable:
            resetTrackingState()
            CGEvent.tapEnable(tap: tap, enable: true)
            if CGEvent.tapIsEnabled(tap: tap) {
                consecutiveTapRecoveryFailures = 0
            } else {
                consecutiveTapRecoveryFailures += 1
            }
        case .recreate:
            resetTrackingState()
            consecutiveTapRecoveryFailures = 0
            reinstallEventTapForUpdatedMask()
        }
    }

    private func reinstallEventTapForUpdatedMask() {
        stopTapWatchdog()
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        runLoopSource = nil
        eventTap = nil
        isMonitoring = installEventTap()
    }

    func stop() {
        guard isMonitoring || eventTap != nil else { return }

        stopTapWatchdog()
        consecutiveTapRecoveryFailures = 0

        if let tapDisabler {
            tapDisabler(self)
        }

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }

        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }

        runLoopSource = nil
        eventTap = nil
        isMonitoring = false
        resetTrackingState()
    }

    deinit {
        stop()
    }

    private func handleEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return Unmanaged.passUnretained(event)

        case .flagsChanged:
            currentFlags = event.flags
            return handleFlagsChanged(event)

        case .keyDown:
            currentFlags = event.flags
            return handleKeyDown(event)

        case .keyUp:
            currentFlags = event.flags
            return handleKeyUp(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleFlagsChanged(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let result = monitorState.handleFlagsChanged(flags: currentFlags)
        handleMonitorResult(result)

        return shouldSuppressFlagsChangedEvent(event, flags: currentFlags, result: result)
            ? nil
            : Unmanaged.passUnretained(event)
    }

    private func handleKeyDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let result = monitorState.handleKeyDown(UInt16(keyCode), flags: currentFlags)
        handleMonitorResult(result)

        return shouldSuppressKeyEvent(keyCode: keyCode, flags: currentFlags)
            ? nil
            : Unmanaged.passUnretained(event)
    }

    private func handleKeyUp(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let result = monitorState.handleKeyUp(UInt16(keyCode), flags: currentFlags)
        handleMonitorResult(result)

        return shouldSuppressKeyEvent(keyCode: keyCode, flags: currentFlags)
            ? nil
            : Unmanaged.passUnretained(event)
    }

    static func shouldSuppressFlagsChangedDecision(
        suppressesMatchedEvents: Bool,
        shortcut: ActivationShortcut,
        keyCode: CGKeyCode,
        flags: CGEventFlags,
        result: ShortcutMonitorResult
    ) -> Bool {
        guard suppressesMatchedEvents, shortcut.isModifierOnly else {
            return false
        }

        // Never swallow modifier releases so the OS and active app do not observe stuck modifiers.
        if result.didRelease {
            return false
        }

        if result.didPress {
            return true
        }

        return ShortcutEventSuppression.shouldSuppressFlagsChangedEvent(
            suppressesMatchedEvents: true,
            shortcut: shortcut,
            keyCode: keyCode,
            flags: flags
        )
    }

    private func shouldSuppressFlagsChangedEvent(
        _ event: CGEvent,
        flags: CGEventFlags,
        result: ShortcutMonitorResult
    ) -> Bool {
        guard suppressesMatchedEvents, shortcut.isModifierOnly, !result.didRelease else {
            return false
        }
        if result.didPress {
            return true
        }
        guard ShortcutEventSuppression.normalizedFlags(flags) == cachedExpectedCGFlags else {
            return false
        }
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        return ShortcutEventSuppression.shouldSuppressFlagsChangedEvent(
            suppressesMatchedEvents: true,
            shortcut: shortcut,
            expectedFlags: cachedExpectedCGFlags,
            keyCode: keyCode,
            flags: flags
        )
    }

    private func shouldSuppressKeyEvent(keyCode: CGKeyCode, flags: CGEventFlags) -> Bool {
        guard suppressesMatchedEvents else {
            return false
        }

        guard ShortcutEventSuppression.normalizedFlags(flags) == cachedExpectedCGFlags else {
            return false
        }

        return monitorState.expectsKeyCode(UInt16(keyCode))
    }

    private func handleMonitorResult(_ result: ShortcutMonitorResult) {
        guard reportsMatchedEvents else {
            return
        }

        if result.didPress {
            delegate?.shortcutMonitorDidPress()
            onPress?()
        }

        if result.didRelease {
            delegate?.shortcutMonitorDidRelease()
            onRelease?()
        }
    }

    private func resetTrackingState() {
        currentFlags = []
        monitorState.reset()
    }
}
