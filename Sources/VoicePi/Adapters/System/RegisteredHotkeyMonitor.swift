import Carbon.HIToolbox
import Foundation

final class RegisteredHotkeyMonitor {
    weak var delegate: ShortcutMonitorDelegate?
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    let hotKeyIdentifier: UInt32
    let allowBareEscape: Bool

    var shortcut: ActivationShortcut = .default {
        didSet {
            guard oldValue != shortcut else { return }

            if isMonitoring {
                stop()
                _ = start()
            }
        }
    }

    var canRegisterCurrentShortcut: Bool {
        (shortcut.isRegisteredHotkeyCompatible || (allowBareEscape && shortcut.isBareEscapeShortcut))
            && shortcut.keyCode != nil
    }

    private(set) var isMonitoring = false

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var isHotKeyPressed = false
    private let hotKeyBootstrapper: ((RegisteredHotkeyMonitor) -> Bool)?
    private let hotKeyDisabler: ((RegisteredHotkeyMonitor) -> Void)?

    private static let signature: OSType = 0x5650484B // "VPHK"
    private static let identifierLock = NSLock()
    nonisolated(unsafe) private static var nextIdentifier: UInt32 = 1

    static func eventDispatchStatus(shouldHandleEvent: Bool) -> OSStatus {
        shouldHandleEvent ? OSStatus(noErr) : OSStatus(eventNotHandledErr)
    }

    init(
        hotKeyIdentifier: UInt32 = RegisteredHotkeyMonitor.allocateHotKeyIdentifier(),
        allowBareEscape: Bool = false,
        hotKeyBootstrapper: ((RegisteredHotkeyMonitor) -> Bool)? = nil,
        hotKeyDisabler: ((RegisteredHotkeyMonitor) -> Void)? = nil
    ) {
        self.hotKeyIdentifier = hotKeyIdentifier
        self.allowBareEscape = allowBareEscape
        self.hotKeyBootstrapper = hotKeyBootstrapper
        self.hotKeyDisabler = hotKeyDisabler
    }

    @discardableResult
    func start() -> Bool {
        guard !isMonitoring else { return true }

        let didStart = hotKeyBootstrapper?(self) ?? installHotKey()
        isMonitoring = didStart
        return didStart
    }

    func stop() {
        guard isMonitoring || hotKeyRef != nil || handlerRef != nil else { return }

        if let hotKeyDisabler {
            hotKeyDisabler(self)
        } else {
            uninstallHotKey()
        }

        isMonitoring = false
        isHotKeyPressed = false
    }

    deinit {
        stop()
    }

    private func installHotKey() -> Bool {
        guard hotKeyRef == nil, handlerRef == nil else { return true }
        guard canRegisterCurrentShortcut, let keyCode = shortcut.keyCode else {
            return false
        }

        var eventTypes = [
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            ),
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyReleased)
            )
        ]

        let userInfo = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userInfo in
                guard let event, let userInfo else {
                    return RegisteredHotkeyMonitor.eventDispatchStatus(shouldHandleEvent: false)
                }

                let monitor = Unmanaged<RegisteredHotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                return monitor.handleHotKeyEvent(event)
            },
            eventTypes.count,
            &eventTypes,
            userInfo,
            &handlerRef
        )

        guard handlerStatus == noErr else {
            handlerRef = nil
            return false
        }

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: hotKeyIdentifier)
        let registrationStatus = RegisterEventHotKey(
            UInt32(keyCode),
            shortcut.carbonModifierFlags,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard registrationStatus == noErr else {
            if let handlerRef {
                RemoveEventHandler(handlerRef)
                self.handlerRef = nil
            }
            return false
        }

        return true
    }

    private func uninstallHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }

        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    private func handleHotKeyEvent(_ event: EventRef) -> OSStatus {
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )

        guard status == noErr else {
            return Self.eventDispatchStatus(shouldHandleEvent: false)
        }

        guard hotKeyID.signature == Self.signature else {
            return Self.eventDispatchStatus(shouldHandleEvent: false)
        }

        guard hotKeyID.id == hotKeyIdentifier else {
            return Self.eventDispatchStatus(shouldHandleEvent: false)
        }

        guard processHotKeyEventKind(GetEventKind(event)) else {
            return Self.eventDispatchStatus(shouldHandleEvent: false)
        }

        return Self.eventDispatchStatus(shouldHandleEvent: true)
    }

    @discardableResult
    func processHotKeyEventKind(_ eventKind: UInt32) -> Bool {
        switch eventKind {
        case UInt32(kEventHotKeyPressed):
            guard !isHotKeyPressed else { return true }
            isHotKeyPressed = true
            delegate?.shortcutMonitorDidPress()
            onPress?()
            return true
        case UInt32(kEventHotKeyReleased):
            guard isHotKeyPressed else { return true }
            isHotKeyPressed = false
            delegate?.shortcutMonitorDidRelease()
            onRelease?()
            return true
        default:
            return false
        }
    }

    private static func allocateHotKeyIdentifier() -> UInt32 {
        identifierLock.withLock {
            let identifier = nextIdentifier
            nextIdentifier += 1
            return identifier
        }
    }
}
