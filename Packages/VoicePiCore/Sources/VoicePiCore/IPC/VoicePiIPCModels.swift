import Foundation

// MARK: - Darwin Notification Names

/// Canonical Darwin notification names bridging Host App, Keyboard Extension, and Live Activity.
public enum VoicePiDarwinNotificationName {
    /// Keyboard / Widget -> Host App command signal.
    public static let command = "group.com.pidal.voicepi.shared.ipc.command"

    /// Host App -> Keyboard session snapshot change signal.
    public static let stateChanged = "group.com.pidal.voicepi.shared.ipc.state"

    /// Host App -> Keyboard shared config or lexicon update signal.
    public static let configChanged = "group.com.pidal.voicepi.shared.ipc.config"
}

// MARK: - IPC Command Action

/// Actions sent from the Keyboard Extension or Widget Extension to the Host App.
public enum VoicePiIPCAction: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case startRecording
    case stopRecording
    case cancelRecording
    case useRaw
    case retryRefinement
    case selectProfile
    case endWarmSession
    case ackCommit
}

// MARK: - IPC Command Payload

/// Atomic command envelope written to `voicepi_ipc_command.json` before posting
/// `VoicePiDarwinNotificationName.command`.
public struct VoicePiIPCCommand: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let action: VoicePiIPCAction
    public let profileID: String?
    public let sequenceID: UInt64?
    public let generation: UInt64?
    public let createdAt: TimeInterval

    public init(
        id: UUID = UUID(),
        action: VoicePiIPCAction,
        profileID: String? = nil,
        sequenceID: UInt64? = nil,
        generation: UInt64? = nil,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.action = action
        self.profileID = profileID
        self.sequenceID = sequenceID
        self.generation = generation
        self.createdAt = createdAt
    }

    public static func startRecording(
        profileID: String? = nil,
        generation: UInt64? = nil,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) -> VoicePiIPCCommand {
        VoicePiIPCCommand(
            action: .startRecording,
            profileID: profileID,
            generation: generation,
            createdAt: createdAt
        )
    }

    public static func stopRecording(
        profileID: String? = nil,
        generation: UInt64? = nil,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) -> VoicePiIPCCommand {
        VoicePiIPCCommand(
            action: .stopRecording,
            profileID: profileID,
            generation: generation,
            createdAt: createdAt
        )
    }

    public static func ackCommit(
        sequenceID: UInt64,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) -> VoicePiIPCCommand {
        VoicePiIPCCommand(
            action: .ackCommit,
            sequenceID: sequenceID,
            createdAt: createdAt
        )
    }
}

// MARK: - Session Phase

/// Lifecycle phase of the Host App's background warm audio session.
public enum VoicePiSessionPhase: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case inactive
    case standby
    case recording
    case finalizing
    case refining
    case refinementFailed
    case readyToCommit
    case failed

    /// Whether the warm session is currently alive (anything other than `.inactive`).
    public var isWarmActive: Bool {
        self != .inactive
    }

    /// Whether the microphone is actively streaming audio into ASR.
    public var isCapturingAudio: Bool {
        self == .recording
    }
}

// MARK: - Session Snapshot

/// Atomic state snapshot written by the Host App to `voicepi_ipc_session.json`
/// and read by the Keyboard Extension upon `VoicePiDarwinNotificationName.stateChanged`.
public struct VoicePiSessionSnapshot: Codable, Equatable, Sendable {
    public static let defaultBarCount = 5
    public static let defaultLevels: [Float] = [0, 0, 0, 0, 0]

    /// Deterministic fallback instance identifier used for `.inactive` and legacy JSON
    /// payloads written before `sessionInstanceID` existed.
    public static let legacySessionInstanceID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    public var phase: VoicePiSessionPhase
    public var generation: UInt64
    public var sequenceID: UInt64
    public var heartbeatAt: TimeInterval
    public var sleepDeadlineAt: TimeInterval?
    public var activeProfileID: String?
    public var provider: ASRProvider
    public var levels: [Float]
    public var elapsedSeconds: Double
    public var partialText: String
    public var rawText: String
    public var finalText: String
    public var firstPartialMs: Int?
    public var errorCode: String?
    public var errorMessage: String?
    public var sessionInstanceID: UUID

    public init(
        phase: VoicePiSessionPhase = .inactive,
        generation: UInt64 = 0,
        sequenceID: UInt64 = 0,
        heartbeatAt: TimeInterval = 0,
        sleepDeadlineAt: TimeInterval? = nil,
        activeProfileID: String? = nil,
        provider: ASRProvider = .openAICompatible,
        levels: [Float] = VoicePiSessionSnapshot.defaultLevels,
        elapsedSeconds: Double = 0,
        partialText: String = "",
        rawText: String = "",
        finalText: String = "",
        firstPartialMs: Int? = nil,
        errorCode: String? = nil,
        errorMessage: String? = nil,
        sessionInstanceID: UUID = UUID()
    ) {
        self.phase = phase
        self.generation = generation
        self.sequenceID = sequenceID
        self.heartbeatAt = heartbeatAt
        self.sleepDeadlineAt = sleepDeadlineAt
        self.activeProfileID = activeProfileID
        self.provider = provider
        self.levels = Self.normalizeLevels(levels)
        self.elapsedSeconds = max(0, elapsedSeconds)
        self.partialText = partialText
        self.rawText = rawText
        self.finalText = finalText
        self.firstPartialMs = firstPartialMs
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.sessionInstanceID = sessionInstanceID
    }

    /// Canonical inactive snapshot when no warm audio session is running.
    public static let inactive = VoicePiSessionSnapshot(
        phase: .inactive,
        sessionInstanceID: VoicePiSessionSnapshot.legacySessionInstanceID
    )

    /// Returns `true` when the Host App warm session is non-inactive and its latest
    /// heartbeat is strictly fresher than `maxAge` seconds (default: 6.0s).
    public func isWarmAlive(now: TimeInterval, maxAge: TimeInterval = 6.0) -> Bool {
        guard phase != .inactive, maxAge > 0 else { return false }
        return (now - heartbeatAt) < maxAge
    }

    /// Returns `true` when this snapshot carries an uncommitted final result whose
    /// monotonic `sequenceID` exceeds `lastCommittedSequenceID`.
    public func hasUncommittedResult(lastCommittedSequenceID: UInt64) -> Bool {
        phase == .readyToCommit
            && sequenceID > lastCommittedSequenceID
            && !finalText.isEmpty
    }

    /// Normalizes arbitrary audio level arrays into exactly 5 bars clamped to `0...1`.
    public static func normalizeLevels(_ raw: [Float]) -> [Float] {
        var result = [Float](repeating: 0, count: defaultBarCount)
        let count = min(raw.count, defaultBarCount)
        for index in 0..<count {
            let value = raw[index]
            if value.isFinite {
                result[index] = min(max(value, 0), 1)
            }
        }
        return result
    }

    enum CodingKeys: String, CodingKey {
        case phase
        case generation
        case sequenceID
        case heartbeatAt
        case sleepDeadlineAt
        case activeProfileID
        case provider
        case levels
        case elapsedSeconds
        case partialText
        case rawText
        case finalText
        case firstPartialMs
        case errorCode
        case errorMessage
        case sessionInstanceID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.phase = try container.decodeIfPresent(VoicePiSessionPhase.self, forKey: .phase) ?? .inactive
        self.generation = try container.decodeIfPresent(UInt64.self, forKey: .generation) ?? 0
        self.sequenceID = try container.decodeIfPresent(UInt64.self, forKey: .sequenceID) ?? 0
        self.heartbeatAt = try container.decodeIfPresent(TimeInterval.self, forKey: .heartbeatAt) ?? 0
        self.sleepDeadlineAt = try container.decodeIfPresent(TimeInterval.self, forKey: .sleepDeadlineAt)
        self.activeProfileID = try container.decodeIfPresent(String.self, forKey: .activeProfileID)
        self.provider = try container.decodeIfPresent(ASRProvider.self, forKey: .provider) ?? .openAICompatible
        let decodedLevels = try container.decodeIfPresent([Float].self, forKey: .levels) ?? Self.defaultLevels
        self.levels = Self.normalizeLevels(decodedLevels)
        self.elapsedSeconds = max(0, try container.decodeIfPresent(Double.self, forKey: .elapsedSeconds) ?? 0)
        self.partialText = try container.decodeIfPresent(String.self, forKey: .partialText) ?? ""
        self.rawText = try container.decodeIfPresent(String.self, forKey: .rawText) ?? ""
        self.finalText = try container.decodeIfPresent(String.self, forKey: .finalText) ?? ""
        self.firstPartialMs = try container.decodeIfPresent(Int.self, forKey: .firstPartialMs)
        self.errorCode = try container.decodeIfPresent(String.self, forKey: .errorCode)
        self.errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        self.sessionInstanceID = try container.decodeIfPresent(UUID.self, forKey: .sessionInstanceID)
            ?? Self.legacySessionInstanceID
    }
}
