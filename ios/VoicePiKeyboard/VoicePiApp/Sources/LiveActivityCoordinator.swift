import Foundation
import OSLog
import VoicePiCore

#if canImport(ActivityKit)
import ActivityKit
#endif

#if canImport(WidgetKit)
import WidgetKit
#endif

/// Manages the lifecycle of `Activity<VoicePiSessionAttributes>` and Control Center widget reloads.
///
/// All `ActivityKit` mutations (`request`, `update`, `end`) are serialized onto a single FIFO
/// async chain so rapid updates, `armWarmSession()`, and `endWarmSessionAndWait()` can never
/// race, leave zombie Live Activities on suspension, or create duplicate activities.
@MainActor
public final class LiveActivityCoordinator {
    public static let controlCenterKind = VoicePiControlWidgetKind.warmSession
    public static let minimumStreamingUpdateInterval: TimeInterval = 0.50

    private static let logger = Logger(subsystem: "com.pidal.voicepi", category: "LiveActivity")

    private var lastUpdateAt: TimeInterval = 0
    private var lastPublishedPhase: VoicePiSessionPhase?
    private var lastPublishedProfileTitle: String?
    private var lastWarmControlState: Bool?
    private var operationChain: Task<Void, Never>?

    public init() {}

    /// Synchronizes the Dynamic Island / Lock Screen Live Activity and Control Center toggle
    /// without waiting for ActivityKit IPC completion (used for throttled streaming updates).
    public func sync(
        snapshot: VoicePiSessionSnapshot,
        activeProfileTitle: String,
        showLiveActivity: Bool,
        now: TimeInterval = Date().timeIntervalSince1970
    ) {
        _ = enqueueSync(
            snapshot: snapshot,
            activeProfileTitle: activeProfileTitle,
            showLiveActivity: showLiveActivity,
            now: now
        )
    }

    /// Synchronizes the Live Activity and awaits completion on the serialized ActivityKit queue.
    /// Used by `armWarmSession()` so `AudioRecordingIntent` background launches finish
    /// `Activity.request(...)` before returning from `perform()`.
    public func syncAndWait(
        snapshot: VoicePiSessionSnapshot,
        activeProfileTitle: String,
        showLiveActivity: Bool,
        now: TimeInterval = Date().timeIntervalSince1970
    ) async {
        if let task = enqueueSync(
            snapshot: snapshot,
            activeProfileTitle: activeProfileTitle,
            showLiveActivity: showLiveActivity,
            now: now
        ) {
            await task.value
        }
    }

    /// Enqueues immediate teardown of all active VoicePi Live Activities (fire-and-forget).
    public func endImmediately() {
        _ = enqueueEnd()
    }

    /// Enqueues teardown of all active VoicePi Live Activities and awaits completion on the
    /// serialized queue. Awaited BEFORE `AVAudioSession` deactivation so iOS cannot suspend
    /// the app with a zombie Dynamic Island activity.
    public func endImmediatelyAndWait() async {
        let task = enqueueEnd()
        await task.value
    }

    /// Refreshes the iOS 18 Control Center / Lock Screen toggle widget state.
    public func reloadControlCenter() {
        #if canImport(WidgetKit)
        if #available(iOS 18.0, *) {
            ControlCenter.shared.reloadControls(ofKind: Self.controlCenterKind)
        }
        #endif
    }

    /// Reports whether system Live Activities are currently authorized for this app.
    public var areActivitiesAuthorized: Bool {
        #if canImport(ActivityKit)
        return ActivityAuthorizationInfo().areActivitiesEnabled
        #else
        return false
        #endif
    }

    // MARK: - Serialized Queue

    @discardableResult
    private func enqueueOperation(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = operationChain
        let next = Task { @MainActor in
            _ = await previous?.value
            await operation()
        }
        operationChain = next
        return next
    }

    private func enqueueSync(
        snapshot: VoicePiSessionSnapshot,
        activeProfileTitle: String,
        showLiveActivity: Bool,
        now: TimeInterval
    ) -> Task<Void, Never>? {
        let isWarmActive = snapshot.phase.isWarmActive
        if lastWarmControlState != isWarmActive {
            lastWarmControlState = isWarmActive
            reloadControlCenter()
        }

        #if canImport(ActivityKit)
        guard isWarmActive, showLiveActivity else {
            lastPublishedPhase = nil
            lastPublishedProfileTitle = nil
            lastUpdateAt = 0
            return enqueueOperation { [weak self] in
                await self?.endAllActivities()
            }
        }

        let phaseChanged = (lastPublishedPhase != snapshot.phase)
        let profileChanged = (lastPublishedProfileTitle != activeProfileTitle)
        let elapsedSinceLastPush = now - lastUpdateAt

        // Enforce <= 2 Hz throttling during continuous streaming updates; always push phase changes immediately.
        if !phaseChanged && !profileChanged && elapsedSinceLastPush < Self.minimumStreamingUpdateInterval {
            return nil
        }

        lastPublishedPhase = snapshot.phase
        lastPublishedProfileTitle = activeProfileTitle
        lastUpdateAt = now

        let contentState = makeContentState(
            from: snapshot,
            activeProfileTitle: activeProfileTitle
        )

        return enqueueOperation { [weak self] in
            await self?.upsertActivity(contentState: contentState)
        }
        #else
        return nil
        #endif
    }

    private func enqueueEnd() -> Task<Void, Never> {
        lastPublishedPhase = nil
        lastPublishedProfileTitle = nil
        lastUpdateAt = 0
        if lastWarmControlState != false {
            lastWarmControlState = false
            reloadControlCenter()
        }

        #if canImport(ActivityKit)
        return enqueueOperation { [weak self] in
            await self?.endAllActivities()
        }
        #else
        return enqueueOperation {}
        #endif
    }

    // MARK: - ActivityKit Operations

    #if canImport(ActivityKit)
    private func makeContentState(
        from snapshot: VoicePiSessionSnapshot,
        activeProfileTitle: String
    ) -> VoicePiSessionAttributes.ContentState {
        let previewSource: String
        switch snapshot.phase {
        case .recording, .finalizing:
            previewSource = snapshot.partialText
        case .refining:
            previewSource = snapshot.rawText.isEmpty ? snapshot.partialText : snapshot.rawText
        case .readyToCommit:
            previewSource = snapshot.finalText
        case .refinementFailed:
            previewSource = snapshot.errorMessage ?? "精炼失败 · 可用原文或重试"
        case .failed:
            let trimmedPartial = snapshot.partialText.trimmingCharacters(in: .whitespacesAndNewlines)
            previewSource = trimmedPartial.isEmpty
                ? (snapshot.errorMessage ?? "识别中断")
                : trimmedPartial
        case .standby, .inactive:
            previewSource = ""
        }

        let compactPreview = previewSource
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(84)

        let sleepDate = snapshot.sleepDeadlineAt.map { Date(timeIntervalSince1970: $0) }
        return VoicePiSessionAttributes.ContentState(
            phaseRawValue: snapshot.phase.rawValue,
            activeProfileTitle: activeProfileTitle,
            providerName: Self.shortProviderName(snapshot.provider),
            partialPreview: String(compactPreview),
            sleepDeadline: sleepDate,
            levels: snapshot.levels,
            elapsedSeconds: Int(snapshot.elapsedSeconds.rounded(.down))
        )
    }

    private func upsertActivity(contentState: VoicePiSessionAttributes.ContentState) async {
        let authInfo = ActivityAuthorizationInfo()
        guard authInfo.areActivitiesEnabled else { return }

        let staleDate = contentState.sleepDeadline?.addingTimeInterval(30)
        let content = ActivityContent(state: contentState, staleDate: staleDate)

        let existingActivities = Activity<VoicePiSessionAttributes>.activities
        if let primary = existingActivities.first {
            // End any excess duplicate activities immediately.
            for excess in existingActivities.dropFirst() {
                await excess.end(nil, dismissalPolicy: .immediate)
            }
            await primary.update(content)
            return
        }

        do {
            let attributes = VoicePiSessionAttributes()
            let created = try Activity<VoicePiSessionAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            // Guard against any system-level duplicate restored concurrently.
            let allNow = Activity<VoicePiSessionAttributes>.activities
            if allNow.count > 1 {
                for extra in allNow where extra.id != created.id {
                    await extra.end(nil, dismissalPolicy: .immediate)
                }
            }
        } catch {
            Self.logger.error("Failed to start VoicePi Live Activity: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func endAllActivities() async {
        let activities = Activity<VoicePiSessionAttributes>.activities
        guard !activities.isEmpty else { return }
        for activity in activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
    #endif

    private static func shortProviderName(_ provider: ASRProvider) -> String {
        switch provider {
        case .aliyun:
            return "阿里云实时"
        case .volcengine:
            return "火山实时"
        case .openAICompatible:
            return "OpenAI"
        }
    }
}
