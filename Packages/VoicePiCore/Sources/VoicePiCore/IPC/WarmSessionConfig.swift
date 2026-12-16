import Foundation

// MARK: - Warm Session Idle Timeout

/// Finite idle timeout window for background warm audio sessions.
///
/// Intentionally bounded to 5 / 15 / 30 minutes with no indefinite or manual-only option
/// to satisfy App Store Review Guideline 2.5.4 (background audio lifecycle hygiene).
public enum WarmSessionIdleTimeout: Int, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30

    public var id: Int { rawValue }

    /// Idle window duration in seconds.
    public var seconds: TimeInterval {
        TimeInterval(rawValue * 60)
    }

    /// Concise human-readable duration label.
    public var displayTitle: String {
        switch self {
        case .fiveMinutes:
            return "5 min"
        case .fifteenMinutes:
            return "15 min"
        case .thirtyMinutes:
            return "30 min"
        }
    }
}

// MARK: - Warm Session Settings

/// Persistent configuration governing background warm audio session behavior.
public struct WarmSessionSettings: Codable, Equatable, Sendable {
    /// Auto-sleep timeout when idle in `.standby` (default: 15 minutes).
    public var idleTimeout: WarmSessionIdleTimeout

    /// Whether to append `.allowBluetoothHFP` on `AVAudioSession`.
    /// Defaults to `false` so AirPods and Bluetooth headsets retain A2DP stereo audio quality.
    public var allowBluetoothHFP: Bool

    /// Whether to display the companion Dynamic Island / Lock Screen Live Activity.
    public var showLiveActivity: Bool

    public init(
        idleTimeout: WarmSessionIdleTimeout = .fifteenMinutes,
        allowBluetoothHFP: Bool = false,
        showLiveActivity: Bool = true
    ) {
        self.idleTimeout = idleTimeout
        self.allowBluetoothHFP = allowBluetoothHFP
        self.showLiveActivity = showLiveActivity
    }

    enum CodingKeys: String, CodingKey {
        case idleTimeout
        case allowBluetoothHFP
        case showLiveActivity
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Guard against missing or unsupported legacy raw values (e.g. removed indefinite values).
        self.idleTimeout = (try? container.decodeIfPresent(WarmSessionIdleTimeout.self, forKey: .idleTimeout)) ?? .fifteenMinutes
        self.allowBluetoothHFP = try container.decodeIfPresent(Bool.self, forKey: .allowBluetoothHFP) ?? false
        self.showLiveActivity = try container.decodeIfPresent(Bool.self, forKey: .showLiveActivity) ?? true
    }
}

// MARK: - Greek Layout Style

/// Key arrangement for the Greek keyboard mode.
public enum GreekLayoutStyle: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case phoneticQWERTY
    case alphabetical

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .phoneticQWERTY:
            return "Phonetic QWERTY"
        case .alphabetical:
            return "Alphabetical"
        }
    }
}

// MARK: - Keyboard Typing Preferences

/// User preferences for the four-mode VoicePi iOS keyboard extension.
public struct KeyboardTypingPreferences: Codable, Equatable, Sendable {
    /// Greek keyboard layout arrangement (default: Phonetic QWERTY).
    public var greekLayoutStyle: GreekLayoutStyle

    /// Whether to boost `SharedLexiconStore` voice/user history terms in Pinyin candidates.
    public var lexiconBoostingEnabled: Bool

    /// Whether to play light tactile feedback on key taps and mode switches.
    public var hapticsEnabled: Bool

    /// Whether typing a single Greek character automatically returns to the prior typing mode.
    public var autoRevertGreekAfterSingleChar: Bool

    /// Duration (in seconds) that the post-commit Undo / Revert-to-Raw capsule stays visible.
    public var postCommitUndoWindowSeconds: Double

    public init(
        greekLayoutStyle: GreekLayoutStyle = .phoneticQWERTY,
        lexiconBoostingEnabled: Bool = true,
        hapticsEnabled: Bool = true,
        autoRevertGreekAfterSingleChar: Bool = false,
        postCommitUndoWindowSeconds: Double = 5.0
    ) {
        self.greekLayoutStyle = greekLayoutStyle
        self.lexiconBoostingEnabled = lexiconBoostingEnabled
        self.hapticsEnabled = hapticsEnabled
        self.autoRevertGreekAfterSingleChar = autoRevertGreekAfterSingleChar
        self.postCommitUndoWindowSeconds = postCommitUndoWindowSeconds
    }

    enum CodingKeys: String, CodingKey {
        case greekLayoutStyle
        case lexiconBoostingEnabled
        case hapticsEnabled
        case autoRevertGreekAfterSingleChar
        case postCommitUndoWindowSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.greekLayoutStyle = (try? container.decodeIfPresent(GreekLayoutStyle.self, forKey: .greekLayoutStyle)) ?? .phoneticQWERTY
        self.lexiconBoostingEnabled = try container.decodeIfPresent(Bool.self, forKey: .lexiconBoostingEnabled) ?? true
        self.hapticsEnabled = try container.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        self.autoRevertGreekAfterSingleChar = try container.decodeIfPresent(Bool.self, forKey: .autoRevertGreekAfterSingleChar) ?? false
        self.postCommitUndoWindowSeconds = try container.decodeIfPresent(Double.self, forKey: .postCommitUndoWindowSeconds) ?? 5.0
    }
}
