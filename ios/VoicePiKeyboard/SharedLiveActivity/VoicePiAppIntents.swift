import AppIntents
import Foundation
import os
import VoicePiCore
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - Control Widget Kind Identifier

/// Shared ControlWidget kind identifier used by both `VoicePiApp` (when reloading
/// Control Center state) and `VoicePiLiveActivityExtension`.
public enum VoicePiControlWidgetKind {
    public static let warmSession = "com.pidal.voicepi.WarmSessionControl"
}

// MARK: - Intent Errors

/// Localized user-facing errors surfaced by iOS AppIntents / Control Center when
/// a background warm-session request cannot be fulfilled.
public enum VoicePiIntentError: Error, LocalizedError, CustomLocalizedStringResourceConvertible, Equatable, Sendable {
    case unableToArmWarmSession

    public var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unableToArmWarmSession:
            return "无法开启后台语音会话，请检查麦克风权限后在 VoicePi 中重试。"
        }
    }

    public var errorDescription: String? {
        String(localized: localizedStringResource)
    }
}

// MARK: - Shared Intent Action & Runtime Bridge

/// Actions dispatched from AppIntents (Control Center, Lock Screen, Action Button,
/// and Dynamic Island / Live Activity buttons) to the Host App warm session runtime.
public enum VoicePiIntentAction: Equatable, Hashable, Sendable {
    case toggleWarmSession(isOn: Bool)
    case stopRecording
    case endWarmSession
}

/// Process-local runtime bridge compiled into both `VoicePiApp` and
/// `VoicePiLiveActivityExtension`.
///
/// Inside `VoicePiApp`, `WarmAudioSessionManager` registers an in-process handler at
/// startup so iOS 18 `AudioRecordingIntent` and `LiveActivityIntent` calls act
/// directly with zero hops. When invoked without an in-process handler (for example
/// inside the widget extension process), commands fall back to the App Group IPC
/// store + Darwin notification bus.
public final class VoicePiIntentRuntime: @unchecked Sendable {
    public static let shared = VoicePiIntentRuntime()

    private let handlerLock = OSAllocatedUnfairLock<(@Sendable (VoicePiIntentAction) async -> Bool)?>(
        initialState: nil
    )
    private let ipcStore: AppGroupIPCStore
    private let notificationBridge: any DarwinNotificationBridging

    public init(
        ipcStore: AppGroupIPCStore = AppGroupIPCStore(),
        notificationBridge: any DarwinNotificationBridging = DarwinNotificationBridge.shared
    ) {
        self.ipcStore = ipcStore
        self.notificationBridge = notificationBridge
    }

    public func register(handler: @escaping @Sendable (VoicePiIntentAction) async -> Bool) {
        handlerLock.withLock { $0 = handler }
    }

    public func unregisterHandler() {
        handlerLock.withLock { $0 = nil }
    }

    public func isWarmSessionActive() -> Bool {
        ipcStore.readSessionOrInactive().isWarmAlive(now: Date().timeIntervalSince1970)
    }

    public func dispatch(_ action: VoicePiIntentAction) async -> Bool {
        let registeredHandler = handlerLock.withLock { $0 }
        if let registeredHandler {
            return await registeredHandler(action)
        }
        return dispatchViaIPC(action)
    }

    private func dispatchViaIPC(_ action: VoicePiIntentAction) -> Bool {
        let ipcAction: VoicePiIPCAction
        switch action {
        case .stopRecording:
            ipcAction = .stopRecording
        case .endWarmSession:
            ipcAction = .endWarmSession
        case .toggleWarmSession(let isOn):
            guard !isOn else {
                // Arming the background audio session requires the host app's registered handler.
                return false
            }
            ipcAction = .endWarmSession
        }

        let command = VoicePiIPCCommand(action: ipcAction)
        do {
            try ipcStore.enqueueCommand(command)
            notificationBridge.post(VoicePiDarwinNotificationName.command)
            return true
        } catch {
            return false
        }
    }

    fileprivate static func reloadWarmSessionControl() {
        #if canImport(WidgetKit)
        ControlCenter.shared.reloadControls(ofKind: VoicePiControlWidgetKind.warmSession)
        #endif
    }
}

// MARK: - iOS 18 Background Session & Live Activity AppIntents

/// Control Center / Lock Screen / Action Button toggle intent that silently arms
/// or releases the background warm voice session without foregrounding the app.
public struct ToggleWarmVoiceSessionIntent: SetValueIntent, AudioRecordingIntent, LiveActivityIntent {
    public static let title: LocalizedStringResource = "后台语音会话"
    public static let description = IntentDescription(
        "无需跳转主应用，一键开启或关闭 VoicePi 后台语音会话与灵动岛。"
    )
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "后台语音会话")
    public var value: Bool

    public init() {}

    public init(value: Bool) {
        self.value = value
    }

    public func perform() async throws -> some IntentResult {
        let succeeded = await VoicePiIntentRuntime.shared.dispatch(.toggleWarmSession(isOn: value))
        VoicePiIntentRuntime.reloadWarmSessionControl()
        if value && !succeeded {
            throw VoicePiIntentError.unableToArmWarmSession
        }
        return .result()
    }
}

/// Interactive Live Activity button intent that stops active dictation and triggers
/// finalization/commit without leaving the current app.
public struct StopRecordingLiveIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "停止录音"
    public static let description = IntentDescription("停止当前语音采集并提交转写文本。")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        _ = await VoicePiIntentRuntime.shared.dispatch(.stopRecording)
        return .result()
    }
}

/// Interactive Live Activity button intent that terminates the warm background
/// audio session and dismisses the Live Activity.
public struct EndWarmSessionLiveIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "结束保活"
    public static let description = IntentDescription("关闭 VoicePi 后台语音保活并释放麦克风会话。")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        _ = await VoicePiIntentRuntime.shared.dispatch(.endWarmSession)
        VoicePiIntentRuntime.reloadWarmSessionControl()
        return .result()
    }
}
