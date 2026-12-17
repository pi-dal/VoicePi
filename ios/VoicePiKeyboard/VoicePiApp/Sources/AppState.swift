import AVFAudio
import Foundation
import Observation
import SwiftUI
import UIKit
import VoicePiCore

/// Single source of truth for the VoicePi iOS Host App UI, persisted shared configuration,
/// history & heatmap aggregations, verification probes, onboarding state, and cold-start banners.
@MainActor
@Observable
public final class AppState {
    private static let onboardingCompletedKey = "voicepi.ios.hasCompletedOnboarding.v2"

    // MARK: Navigation & Presentation

    public var selectedTab: VoicePiAppTab = .session
    public var showHistoryDestination: Bool = false
    public var showOnboardingSheet: Bool = false
    public var showReturnToPreviousAppBanner: Bool = false
    public var hasCompletedOnboarding: Bool

    // MARK: Shared Domain Data

    public var config: VoicePiSharedConfig
    public private(set) var historyEntries: [HistoryEntry] = []
    public private(set) var dailyActivityBuckets: [DailyActivityBucket] = []
    public private(set) var learnedPhraseCount: Int = 0
    public private(set) var asrVerification: VerificationState = .unverified
    public private(set) var refinementVerification: VerificationState = .unverified
    public private(set) var diagnostics: PermissionDiagnostics = PermissionDiagnostics()
    public private(set) var isDemoMode: Bool = false

    // MARK: Coordinated Services

    public let sessionManager: WarmAudioSessionManager

    private let sharedDefaults: SharedProfileDefaults
    private let historyStore: HistoryStore?
    private let lexiconStore: SharedLexiconStore
    private let verificationClient: APIVerificationClient
    private let darwinBridge: any DarwinNotificationBridging
    private let userDefaults: UserDefaults

    public init(
        sharedDefaults: SharedProfileDefaults = SharedProfileDefaults(),
        historyStore: HistoryStore? = try? HistoryStore(),
        lexiconStore: SharedLexiconStore = SharedLexiconStore(),
        verificationClient: APIVerificationClient = APIVerificationClient(),
        darwinBridge: any DarwinNotificationBridging = DarwinNotificationBridge.shared,
        sessionManager: WarmAudioSessionManager? = nil,
        userDefaults: UserDefaults = .standard,
        processArguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        self.sharedDefaults = sharedDefaults
        self.historyStore = historyStore
        self.lexiconStore = lexiconStore
        self.verificationClient = verificationClient
        self.darwinBridge = darwinBridge
        self.userDefaults = userDefaults

        var loadedConfig = sharedDefaults.sharedConfig
        if loadedConfig.refinementConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            loadedConfig.refinementConfig.enabled = false
        }
        self.config = loadedConfig
        self.hasCompletedOnboarding = userDefaults.bool(forKey: Self.onboardingCompletedKey)

        self.sessionManager = sessionManager ?? WarmAudioSessionManager(
            darwinBridge: darwinBridge,
            sharedDefaults: sharedDefaults,
            historyStore: historyStore,
            lexiconStore: lexiconStore
        )

        wireSessionCallbacks()
        registerAppIntentHandler()
        self.sessionManager.startObservingCommands()

        #if DEBUG
        let demoApplied = applyLaunchArgumentsIfNeeded(processArguments)
        if !demoApplied {
            refreshHistoryAndLexicon()
            refreshDiagnostics()
            showOnboardingSheet = !hasCompletedOnboarding && !config.asrConfig.isConfigured(for: config.asrConfig.provider)
        }
        #else
        refreshHistoryAndLexicon()
        refreshDiagnostics()
        showOnboardingSheet = !hasCompletedOnboarding && !config.asrConfig.isConfigured(for: config.asrConfig.provider)
        #endif
    }

    // MARK: - Computed Metrics

    public var todayTranscriptCount: Int {
        let calendar = Calendar.current
        let directCount = historyEntries.filter { calendar.isDateInToday($0.createdAt) }.count
        if isDemoMode, let todayBucket = dailyActivityBuckets.last {
            return max(directCount, todayBucket.count)
        }
        return directCount
    }

    public var averageDailyTranscripts: Int {
        guard !dailyActivityBuckets.isEmpty else { return 0 }
        let total = dailyActivityBuckets.reduce(0) { $0 + $1.count }
        let activeDays = max(1, dailyActivityBuckets.filter { $0.count > 0 }.count)
        return max(0, Int((Double(total) / Double(activeDays)).rounded()))
    }

    public var totalCommitDisplayCount: Int {
        max(config.usageStats.commitCount, historyEntries.count)
    }

    public var formattedTotalAudioDuration: String {
        let totalSeconds = max(
            config.usageStats.totalAudioSeconds,
            Double(historyEntries.reduce(0) { $0 + $1.recordingDurationMilliseconds }) / 1000.0
        )
        let rounded = Int(totalSeconds.rounded())
        if rounded >= 3600 {
            return String(format: "%.1fh", Double(rounded) / 3600.0)
        }
        if rounded >= 60 {
            return "\(rounded / 60)m"
        }
        return "\(rounded)s"
    }

    public var occupiedKeyboardSlotCount: Int {
        config.keyboardActiveProfiles.filter { $0.profile != nil }.count
    }

    public var pipelineSummaryText: String {
        if config.refinementConfig.isEffectivelyActive {
            return "\(config.asrConfig.provider.pipelineLabel) · 润色已开"
        }
        return config.asrConfig.provider.pipelineLabel
    }

    // MARK: - Persistence & Refresh

    public func persistConfig(notifyKeyboard: Bool = true) {
        guard !isDemoMode else {
            sessionManager.syncSettings(config)
            return
        }
        sharedDefaults.sharedConfig = config
        sessionManager.syncSettings(config)
        if notifyKeyboard {
            darwinBridge.post(VoicePiDarwinNotificationName.configChanged)
        }
    }

    public func refreshAllData() {
        guard !isDemoMode else {
            refreshDiagnostics()
            return
        }
        var reloaded = sharedDefaults.sharedConfig
        if !hasCompletedOnboarding,
           !showOnboardingSheet,
           reloaded.refinementConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reloaded.refinementConfig.enabled = false
        }
        config = reloaded
        refreshHistoryAndLexicon()
        refreshDiagnostics()
    }

    public func refreshHistoryAndLexicon() {
        guard !isDemoMode else { return }
        if let historyStore, let doc = try? historyStore.loadHistory() {
            historyEntries = doc.entries
        } else {
            historyEntries = []
        }
        dailyActivityBuckets = Self.buildTwentyDayBuckets(from: historyEntries)
        learnedPhraseCount = lexiconStore.loadLexicon().count
    }

    public func refreshDiagnostics() {
        let micStatus: MicrophonePermissionStatus
        switch AVAudioApplication.shared.recordPermission {
        case .granted: micStatus = .granted
        case .denied: micStatus = .denied
        case .undetermined: micStatus = .undetermined
        @unknown default: micStatus = .undetermined
        }

        let keyboards = (UserDefaults.standard.array(forKey: "AppleKeyboards") as? [String]) ?? []
        let keyboardInstalled = keyboards.contains { $0.localizedCaseInsensitiveContains("VoicePi") }

        diagnostics = PermissionDiagnostics(
            microphone: isDemoMode ? .granted : micStatus,
            keyboardEnabled: isDemoMode ? true : keyboardInstalled,
            liveActivitiesEnabled: isDemoMode ? true : LiveActivityCoordinator().areActivitiesAuthorized
        )
    }

    public func requestMicrophonePermission() async {
        _ = await AVAudioApplication.requestRecordPermission()
        refreshDiagnostics()
    }

    public func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - Deep Links & Onboarding

    public func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "voicepi" else { return }
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()

        if host == "session", path == "/start" {
            selectedTab = .session
            showOnboardingSheet = false
            showReturnToPreviousAppBanner = true
            Task {
                await sessionManager.armWarmSession(config: config)
                refreshDiagnostics()
            }
        } else if host == "session", path.isEmpty {
            // Tapped Live Activity / Dynamic Island — focus Session Hub without cold-start return banner.
            selectedTab = .session
            showOnboardingSheet = false
            refreshDiagnostics()
        } else if host == "session", path == "/end" {
            showReturnToPreviousAppBanner = false
            sessionManager.endWarmSession()
        }
    }

    public func completeOnboarding() {
        hasCompletedOnboarding = true
        showOnboardingSheet = false
        if !isDemoMode {
            userDefaults.set(true, forKey: Self.onboardingCompletedKey)
            persistConfig()
        }
    }

    public func reopenOnboarding() {
        showOnboardingSheet = true
    }

    // MARK: - Provider Switching & Verification

    public func switchASRProvider(to newProvider: ASRProvider) {
        let previous = config.asrConfig.provider
        guard previous != newProvider else { return }

        let trimmedURL = config.asrConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedURL.isEmpty || trimmedURL == previous.defaultBaseURL {
            config.asrConfig.baseURL = newProvider.defaultBaseURL
        }

        let trimmedModel = config.asrConfig.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedModel.isEmpty || trimmedModel == previous.defaultModel || trimmedModel == "whisper-1" {
            config.asrConfig.model = newProvider.defaultModel
        }

        config.asrConfig.provider = newProvider
        asrVerification = .unverified
        persistConfig()
    }

    public func verifyASR() async {
        asrVerification = .verifying
        let result = await verificationClient.probeASR(config: config.asrConfig)
        switch result {
        case .success:
            asrVerification = config.asrConfig.provider == .volcengine ? .configured : .verified
        case .failure(let error):
            asrVerification = .failed(error)
        }
    }

    public func verifyRefinement() async {
        refinementVerification = .verifying
        let result = await verificationClient.probeRefinement(config: config.refinementConfig)
        switch result {
        case .success:
            refinementVerification = .verified
        case .failure(let error):
            refinementVerification = .failed(error)
        }
    }

    // MARK: - Profile Library & 5-Slot Active Set

    public func selectActiveSlot(_ index: Int) {
        config.markKeyboardActiveIndex(index)
        persistConfig()
        if let profileID = config.activeProfile?.id {
            sessionManager.selectProfile(id: profileID)
        }
    }

    public func createProfile(title: String, promptBody: String, assignSlotIndex: Int? = nil) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        let profile = PromptProfile(
            title: trimmedTitle,
            promptBody: promptBody.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        config.createProfile(profile)
        if let slotIndex = assignSlotIndex {
            config.assignProfileToKeyboard(id: profile.id, at: slotIndex)
        }
        persistConfig()
    }

    public func updateProfile(_ profile: PromptProfile) {
        config.updateProfile(profile)
        persistConfig()
    }

    public func deleteProfile(id: String) {
        config.deleteProfile(by: id)
        if config.profiles.isEmpty {
            config.createProfile(.builtInDefault)
            config.assignProfileToKeyboard(id: PromptProfile.builtInDefault.id, at: 0)
            config.markKeyboardActiveIndex(0)
        }
        persistConfig()
    }

    public func assignProfile(id: String, toSlot slotIndex: Int) {
        config.assignProfileToKeyboard(id: id, at: slotIndex)
        persistConfig()
    }

    public func removeProfileFromSlot(_ slotIndex: Int) {
        config.removeProfileFromKeyboard(at: slotIndex)
        persistConfig()
    }

    public func slotIndex(for profileID: String) -> Int? {
        config.keyboardActiveProfileIDs.firstIndex(of: profileID)
    }

    public func firstEmptySlotIndex() -> Int? {
        config.keyboardActiveProfileIDs.firstIndex(where: { $0 == nil })
    }

    // MARK: - History CRUD

    public func deleteHistoryEntry(id: UUID) {
        historyEntries.removeAll { $0.id == id }
        dailyActivityBuckets = Self.buildTwentyDayBuckets(from: historyEntries)
        guard !isDemoMode, let historyStore else { return }
        try? historyStore.saveHistory(HistoryDocument(entries: historyEntries))
    }

    // MARK: - Internal Wiring

    private func wireSessionCallbacks() {
        sessionManager.onCommitRecorded = { [weak self] in
            self?.refreshAllData()
        }
        sessionManager.onConfigProfileChanged = { [weak self] _ in
            guard let self, !self.isDemoMode else { return }
            self.config = self.sharedDefaults.sharedConfig
        }
    }

    private func registerAppIntentHandler() {
        VoicePiIntentRuntime.shared.register { [weak manager = sessionManager] action in
            guard let manager else { return false }
            switch action {
            case .toggleWarmSession(let isOn):
                return await manager.toggleWarmSession(isOn: isOn)
            case .stopRecording:
                await manager.stopRecording()
                return true
            case .endWarmSession:
                await manager.endWarmSessionAndWait()
                return true
            }
        }
    }

    // MARK: - 20-Day Heatmap Aggregation

    public static func buildTwentyDayBuckets(
        from entries: [HistoryEntry],
        endingAt referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [DailyActivityBucket] {
        let todayStart = calendar.startOfDay(for: referenceDate)
        var countsByDay: [Date: Int] = [:]

        for entry in entries {
            let day = calendar.startOfDay(for: entry.createdAt)
            countsByDay[day, default: 0] += 1
        }

        let dates: [Date] = (0..<20).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: todayStart)
        }
        let maxCount = max(1, dates.map { countsByDay[$0] ?? 0 }.max() ?? 1)

        return dates.enumerated().map { index, date in
            let count = countsByDay[date] ?? 0
            let level: Int
            if count == 0 {
                level = 0
            } else {
                let ratio = Double(count) / Double(maxCount)
                switch ratio {
                case ..<0.26: level = 1
                case ..<0.55: level = 2
                case ..<0.82: level = 3
                default: level = 4
                }
            }
            return DailyActivityBucket(id: "day-\(index)", date: date, count: count, intensityLevel: level)
        }
    }

    // MARK: - DEBUG Launch-Argument Seeding

    #if DEBUG
    private func applyLaunchArgumentsIfNeeded(_ args: [String]) -> Bool {
        var requestedTab: VoicePiAppTab?
        var requestedHistoryPush = false
        if let tabIdx = args.firstIndex(of: "--demo-tab"), tabIdx + 1 < args.count {
            let raw = args[tabIdx + 1].lowercased()
            if raw == "history" {
                requestedTab = .session
                requestedHistoryPush = true
            } else {
                requestedTab = VoicePiAppTab(rawValue: raw)
            }
        }
        let demoWarmActive = args.contains("--demo-warm-active")
        let demoOnboarding = args.contains("--demo-onboarding")
        let demoReturnBanner = args.contains("--demo-return-banner")

        guard requestedTab != nil || requestedHistoryPush || demoWarmActive || demoOnboarding || demoReturnBanner else {
            return false
        }

        isDemoMode = true
        let seed = AppDemoFixtures.makeRealisticSeed()
        config = seed.config
        historyEntries = seed.historyEntries
        dailyActivityBuckets = seed.buckets
        learnedPhraseCount = seed.learnedPhraseCount
        asrVerification = .verified
        refinementVerification = .verified
        hasCompletedOnboarding = true

        if let requestedTab {
            selectedTab = requestedTab
        }
        showHistoryDestination = requestedHistoryPush
        if demoWarmActive {
            sessionManager.applyDemoWarmActive(config: config)
        }
        if demoReturnBanner {
            showReturnToPreviousAppBanner = true
        }
        showOnboardingSheet = demoOnboarding
        refreshDiagnostics()
        return true
    }
    #endif
}
