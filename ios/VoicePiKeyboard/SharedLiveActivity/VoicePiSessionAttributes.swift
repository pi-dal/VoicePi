import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// Shared ActivityKit attribute contract compiled into both `VoicePiApp` and
/// `VoicePiLiveActivityExtension` so both processes serialize identical state.
public struct VoicePiSessionAttributes: ActivityAttributes, Hashable, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var phaseRawValue: String
        public var activeProfileTitle: String
        public var providerName: String
        public var partialPreview: String
        public var sleepDeadline: Date?
        public var levels: [Float]
        public var elapsedSeconds: Int

        public init(
            phaseRawValue: String,
            activeProfileTitle: String,
            providerName: String,
            partialPreview: String = "",
            sleepDeadline: Date? = nil,
            levels: [Float] = [0.2, 0.2, 0.2, 0.2, 0.2],
            elapsedSeconds: Int = 0
        ) {
            self.phaseRawValue = phaseRawValue
            self.activeProfileTitle = activeProfileTitle
            self.providerName = providerName
            self.partialPreview = partialPreview
            self.sleepDeadline = sleepDeadline
            self.levels = levels
            self.elapsedSeconds = elapsedSeconds
        }

        public var isStandby: Bool {
            phaseRawValue == "standby"
        }

        public var isRecording: Bool {
            phaseRawValue == "recording"
        }

        public var isRefining: Bool {
            phaseRawValue == "refining" || phaseRawValue == "finalizing"
        }

        public var formattedElapsed: String {
            let clamped = max(0, elapsedSeconds)
            let minutes = clamped / 60
            let seconds = clamped % 60
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }

    public var sessionID: String

    public init(sessionID: String = "voicepi-warm-session") {
        self.sessionID = sessionID
    }
}
#endif
