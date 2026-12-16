import Foundation

// MARK: - Prompt Profile

public struct PromptProfile: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var promptBody: String
    public var isDefault: Bool

    public init(id: String = UUID().uuidString, title: String, promptBody: String, isDefault: Bool = false) {
        self.id = id
        self.title = title
        self.promptBody = promptBody
        self.isDefault = isDefault
    }

    public static let builtInDefault = PromptProfile(
        id: "default",
        title: "Default",
        promptBody: "Please review and clean up this transcription.",
        isDefault: true
    )
}

// MARK: - Legacy Profile Slot (decode compat only)

/// Private: used only to migrate old `slots`-based configs during decode.
private struct _LegacyProfileSlot: Codable {
    let slotIndex: Int
    let profile: PromptProfile?
    let isActive: Bool
}

// MARK: - Shared Configuration

public struct VoicePiSharedConfig: Sendable {
    // MARK: Profile model (library + active set)

    /// Full profile library — can exceed 5 items.
    public var profiles: [PromptProfile]

    /// Fixed 5-position keyboard active set. `nil` = empty slot.
    /// Index 0–4 maps to keyboard selectable positions.
    public var keyboardActiveProfileIDs: [String?]

    /// Which index (0–4) of `keyboardActiveProfileIDs` is currently "in use".
    public var selectedKeyboardActiveIndex: Int

    // MARK: Other config (unchanged)

    public var asrConfig: ASRConfig
    public var refinementConfig: RefinementConfig
    public var usageStats: UsageStats
    public var warmSession: WarmSessionSettings
    public var keyboardPreferences: KeyboardTypingPreferences

    // MARK: Canonical init

    public init(
        profiles: [PromptProfile] = [PromptProfile.builtInDefault],
        keyboardActiveProfileIDs: [String?] = [PromptProfile.builtInDefault.id, nil, nil, nil, nil],
        selectedKeyboardActiveIndex: Int = 0,
        asrConfig: ASRConfig = .init(),
        refinementConfig: RefinementConfig = .init(),
        usageStats: UsageStats = .init(),
        warmSession: WarmSessionSettings = .init(),
        keyboardPreferences: KeyboardTypingPreferences = .init()
    ) {
        self.profiles = profiles
        self.keyboardActiveProfileIDs = keyboardActiveProfileIDs
        self.selectedKeyboardActiveIndex = selectedKeyboardActiveIndex
        self.asrConfig = asrConfig
        self.refinementConfig = refinementConfig
        self.usageStats = usageStats
        self.warmSession = warmSession
        self.keyboardPreferences = keyboardPreferences
    }

    // MARK: Computed

    /// The currently "in use" profile — resolved from `selectedKeyboardActiveIndex`.
    public var activeProfile: PromptProfile? {
        guard selectedKeyboardActiveIndex >= 0,
              selectedKeyboardActiveIndex < keyboardActiveProfileIDs.count,
              let id = keyboardActiveProfileIDs[selectedKeyboardActiveIndex] else {
            return nil
        }
        return profiles.first(where: { $0.id == id })
    }

    /// Enumerated view of the 5 keyboard active positions with resolved profiles.
    /// Useful for UI rendering of active slot cards.
    public var keyboardActiveProfiles: [(index: Int, profile: PromptProfile?)] {
        (0..<5).map { i in
            if let id = keyboardActiveProfileIDs.indices.contains(i) ? keyboardActiveProfileIDs[i] : nil,
               let profile = profiles.first(where: { $0.id == id }) {
                return (i, profile)
            }
            return (i, nil)
        }
    }

    // MARK: Library CRUD

    public mutating func createProfile(_ profile: PromptProfile) {
        profiles.append(profile)
    }

    public mutating func updateProfile(_ profile: PromptProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else {
            // Profile not in library — treat as create
            profiles.append(profile)
            return
        }
        profiles[index] = profile
    }

    public mutating func deleteProfile(by id: String) {
        // Remove from library
        profiles.removeAll(where: { $0.id == id })

        // Clean up all references in keyboard active set
        for i in 0..<keyboardActiveProfileIDs.count {
            if keyboardActiveProfileIDs[i] == id {
                keyboardActiveProfileIDs[i] = nil
            }
        }

        // If the deleted profile was the selected one, converge to a valid active slot
        let currentSlotID = keyboardActiveProfileIDs.indices.contains(selectedKeyboardActiveIndex)
            ? keyboardActiveProfileIDs[selectedKeyboardActiveIndex] : nil
        if currentSlotID == nil {
            if let nextValid = keyboardActiveProfileIDs.firstIndex(where: { $0 != nil }) {
                selectedKeyboardActiveIndex = nextValid
            }
            // else: no valid active profiles remain — index stays as-is (0)
        }
    }

    // MARK: Active Set Management

    public mutating func assignProfileToKeyboard(id: String, at slotIndex: Int) {
        guard slotIndex >= 0, slotIndex < keyboardActiveProfileIDs.count else { return }
        guard profiles.contains(where: { $0.id == id }) else { return }

        // If this profile is already assigned to another slot, clear that slot first
        for i in 0..<keyboardActiveProfileIDs.count where i != slotIndex {
            if keyboardActiveProfileIDs[i] == id {
                keyboardActiveProfileIDs[i] = nil
            }
        }
        keyboardActiveProfileIDs[slotIndex] = id
    }

    public mutating func removeProfileFromKeyboard(at slotIndex: Int) {
        guard slotIndex >= 0, slotIndex < keyboardActiveProfileIDs.count else { return }
        keyboardActiveProfileIDs[slotIndex] = nil

        // If removed slot was the selected one, converge to next valid
        if slotIndex == selectedKeyboardActiveIndex {
            if let nextValid = keyboardActiveProfileIDs.firstIndex(where: { $0 != nil }) {
                selectedKeyboardActiveIndex = nextValid
            }
            // else: no valid active profiles remain
        }
    }

    public mutating func markKeyboardActiveIndex(_ index: Int) {
        guard index >= 0, index < keyboardActiveProfileIDs.count,
              keyboardActiveProfileIDs[index] != nil else { return }
        selectedKeyboardActiveIndex = index
    }
}

// MARK: - VoicePiSharedConfig Codable (with old-slot migration)

extension VoicePiSharedConfig: Codable {
    enum CodingKeys: String, CodingKey {
        case profiles
        case keyboardActiveProfileIDs
        case selectedKeyboardActiveIndex
        case slots              // legacy
        case selectedSlotIndex  // legacy
        case asrConfig
        case refinementConfig
        case usageStats
        case warmSession
        case keyboardPreferences
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        if container.contains(.profiles) {
            // New shape: direct decode
            self.profiles = try container.decodeIfPresent([PromptProfile].self, forKey: .profiles) ?? [PromptProfile.builtInDefault]
            self.keyboardActiveProfileIDs = try container.decodeIfPresent([String?].self, forKey: .keyboardActiveProfileIDs) ?? [PromptProfile.builtInDefault.id, nil, nil, nil, nil]
            self.selectedKeyboardActiveIndex = try container.decodeIfPresent(Int.self, forKey: .selectedKeyboardActiveIndex) ?? 0
        } else if container.contains(.slots) {
            // Migration: old slots model
            let oldSlots = try container.decode([_LegacyProfileSlot].self, forKey: .slots)
            var migratedProfiles: [PromptProfile] = []
            var migratedIDs: [String?] = []
            for slot in oldSlots {
                if let profile = slot.profile {
                    // Deduplicate: only add to library if not already present
                    if !migratedProfiles.contains(where: { $0.id == profile.id }) {
                        migratedProfiles.append(profile)
                    }
                    migratedIDs.append(profile.id)
                } else {
                    migratedIDs.append(nil)
                }
            }
            // Ensure exactly 5 positions
            while migratedIDs.count < 5 { migratedIDs.append(nil) }
            self.profiles = migratedProfiles.isEmpty ? [PromptProfile.builtInDefault] : migratedProfiles
            self.keyboardActiveProfileIDs = Array(migratedIDs.prefix(5))
            self.selectedKeyboardActiveIndex = try container.decodeIfPresent(Int.self, forKey: .selectedSlotIndex) ?? 0
        } else {
            // No profile data at all — fresh defaults
            self.profiles = [PromptProfile.builtInDefault]
            self.keyboardActiveProfileIDs = [PromptProfile.builtInDefault.id, nil, nil, nil, nil]
            self.selectedKeyboardActiveIndex = 0
        }

        self.asrConfig = try container.decodeIfPresent(ASRConfig.self, forKey: .asrConfig) ?? ASRConfig()
        self.refinementConfig = try container.decodeIfPresent(RefinementConfig.self, forKey: .refinementConfig) ?? RefinementConfig()
        self.usageStats = try container.decodeIfPresent(UsageStats.self, forKey: .usageStats) ?? UsageStats()
        self.warmSession = try container.decodeIfPresent(WarmSessionSettings.self, forKey: .warmSession) ?? WarmSessionSettings()
        self.keyboardPreferences = try container.decodeIfPresent(KeyboardTypingPreferences.self, forKey: .keyboardPreferences) ?? KeyboardTypingPreferences()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(profiles, forKey: .profiles)
        try container.encode(keyboardActiveProfileIDs, forKey: .keyboardActiveProfileIDs)
        try container.encode(selectedKeyboardActiveIndex, forKey: .selectedKeyboardActiveIndex)
        try container.encode(asrConfig, forKey: .asrConfig)
        try container.encode(refinementConfig, forKey: .refinementConfig)
        try container.encode(usageStats, forKey: .usageStats)
        try container.encode(warmSession, forKey: .warmSession)
        try container.encode(keyboardPreferences, forKey: .keyboardPreferences)
    }
}

// MARK: - ASR Provider

/// ASR provider identifier — shared between Host App and keyboard runtime.
/// Mirrors macOS ASRBackend remote cases (minus appleSpeech, which has no iOS runtime path
/// since SFSpeechRecognizer is unavailable in keyboard extensions).
///
/// OpenAI-compatible baseURL reuse (e.g., pointing https://api.openai.com to a proxy)
/// is NOT a distinct provider — it's the openAICompatible case with a different baseURL.
public enum ASRProvider: String, CaseIterable, Codable, Sendable {
    case openAICompatible = "openai-compatible"
    case aliyun = "aliyun"
    case volcengine = "volcengine"

    public var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI Compatible"
        case .aliyun: return "Aliyun DashScope"
        case .volcengine: return "Volcengine BigModel"
        }
    }
}

// MARK: - ASR Configuration

public struct ASRConfig: Sendable {
    public var provider: ASRProvider
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var volcengineAppID: String

    // MARK: Canonical init

    /// Canonical initializer — preferred form going forward.
    public init(
        provider: ASRProvider = .openAICompatible,
        baseURL: String = "https://api.openai.com",
        apiKey: String = "",
        model: String = "whisper-1",
        volcengineAppID: String = ""
    ) {
        self.provider = provider
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.volcengineAppID = volcengineAppID
    }

    // MARK: Compatibility init

    /// Compatibility initializer — transitional bridge for existing call sites
    /// that still pass `provider: "openai"` as a String.
    ///
    /// Maps "openai" → .openAICompatible. Any unknown string also maps to
    /// .openAICompatible (safe default).
    ///
    /// - Important: REMOVE in P3 when Host App UI moves to ASRProvider enum directly.
    public init(
        provider: String,
        baseURL: String = "https://api.openai.com",
        apiKey: String = "",
        model: String = "whisper-1",
        volcengineAppID: String = ""
    ) {
        self.provider = ASRProvider(rawValue: provider) ?? {
            if provider == "openai" { return .openAICompatible }
            return .openAICompatible
        }()
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.volcengineAppID = volcengineAppID
    }

    // MARK: Configuration validation

    /// True when baseURL, apiKey, and model are all non-empty.
    public var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespaces).isEmpty
        && !apiKey.trimmingCharacters(in: .whitespaces).isEmpty
        && !model.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// True when the provider-required fields are all non-empty.
    /// Volcengine additionally requires a non-empty `volcengineAppID`.
    public func isConfigured(for provider: ASRProvider) -> Bool {
        switch provider {
        case .volcengine:
            return isConfigured
                && !volcengineAppID.trimmingCharacters(in: .whitespaces).isEmpty
        case .openAICompatible, .aliyun:
            return isConfigured
        }
    }
}

// MARK: - ASRConfig Codable

extension ASRConfig: Codable {
    enum CodingKeys: String, CodingKey {
        case provider
        case baseURL
        case apiKey
        case model
        case volcengineAppID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        // provider: accept old "openai" → .openAICompatible
        let providerString = try container.decodeIfPresent(String.self, forKey: .provider) ?? "openai-compatible"
        self.provider = ASRProvider(rawValue: providerString) ?? {
            if providerString == "openai" { return .openAICompatible }
            return .openAICompatible
        }()

        self.baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? "https://api.openai.com"
        self.apiKey = try container.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        self.model = try container.decodeIfPresent(String.self, forKey: .model) ?? "whisper-1"

        // volcengineAppID: not present in old configs → default ""
        self.volcengineAppID = try container.decodeIfPresent(String.self, forKey: .volcengineAppID) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(provider.rawValue, forKey: .provider)
        try container.encode(baseURL, forKey: .baseURL)
        try container.encode(apiKey, forKey: .apiKey)
        try container.encode(model, forKey: .model)
        try container.encode(volcengineAppID, forKey: .volcengineAppID)
    }
}

// MARK: - Refinement Configuration

public struct RefinementConfig: Codable, Sendable {
    public var provider: String
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var enabled: Bool
    public var autoCommitDelaySeconds: Double

    public init(
        provider: String = "openai",
        baseURL: String = "https://api.openai.com",
        apiKey: String = "",
        model: String = "gpt-4o-mini",
        enabled: Bool = true,
        autoCommitDelaySeconds: Double = 1.0
    ) {
        self.provider = provider
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.enabled = enabled
        self.autoCommitDelaySeconds = autoCommitDelaySeconds
    }

    /// True only when refinement is enabled AND a non-whitespace API key has been configured.
    public var isEffectivelyActive: Bool {
        enabled && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Usage Statistics

public struct UsageStats: Codable, Equatable, Sendable {
    public var commitCount: Int
    public var recordingCount: Int
    public var totalAudioSeconds: Double

    public init(commitCount: Int = 0, recordingCount: Int = 0, totalAudioSeconds: Double = 0) {
        self.commitCount = commitCount
        self.recordingCount = recordingCount
        self.totalAudioSeconds = totalAudioSeconds
    }
}
