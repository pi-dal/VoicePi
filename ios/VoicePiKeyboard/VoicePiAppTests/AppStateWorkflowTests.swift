import Foundation
import XCTest
@testable import VoicePiApp
import VoicePiCore

@MainActor
final class AppStateWorkflowTests: XCTestCase {

    @MainActor
    private struct Harness {
        let tempRoot: URL
        let sharedSuite: String
        let appDefaultsSuite: String
        let appDefaults: UserDefaults
        let sharedDefaults: SharedProfileDefaults
        let ipcStore: AppGroupIPCStore
        let darwinBridge: MockDarwinNotificationBridge
        let historyStore: HistoryStore
        let lexiconStore: SharedLexiconStore
        let audioController: SimulatedAudioCaptureController
        let sessionManager: WarmAudioSessionManager
        let appState: AppState

        init(
            initialConfig: VoicePiSharedConfig = VoicePiSharedConfig(),
            onboardingAlreadyCompleted: Bool = false
        ) throws {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("voicepi-appstate-tests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

            let sharedSuite = "com.voicepi.tests.shared.\(UUID().uuidString)"
            let appDefaultsSuite = "com.voicepi.tests.app.\(UUID().uuidString)"
            let appDefaults = UserDefaults(suiteName: appDefaultsSuite)!
            appDefaults.removePersistentDomain(forName: appDefaultsSuite)
            if onboardingAlreadyCompleted {
                appDefaults.set(true, forKey: "voicepi.ios.hasCompletedOnboarding.v2")
            }

            let sharedDefaults = SharedProfileDefaults(suiteName: sharedSuite)
            sharedDefaults.sharedConfig = initialConfig

            let ipcDir = root.appendingPathComponent("IPC", isDirectory: true)
            let historyDir = root.appendingPathComponent("History", isDirectory: true)
            let lexiconDir = root.appendingPathComponent("Lexicon", isDirectory: true)
            try FileManager.default.createDirectory(at: ipcDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: historyDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: lexiconDir, withIntermediateDirectories: true)

            let ipcStore = AppGroupIPCStore(directoryURL: ipcDir)
            let darwinBridge = MockDarwinNotificationBridge()
            let historyStore = HistoryStore(historyDirectoryURL: historyDir)
            let lexiconStore = SharedLexiconStore(directoryURL: lexiconDir)
            let audioController = SimulatedAudioCaptureController()

            let sessionManager = WarmAudioSessionManager(
                ipcStore: ipcStore,
                darwinBridge: darwinBridge,
                sharedDefaults: sharedDefaults,
                historyStore: historyStore,
                lexiconStore: lexiconStore,
                audioController: audioController
            )

            let appState = AppState(
                sharedDefaults: sharedDefaults,
                historyStore: historyStore,
                lexiconStore: lexiconStore,
                darwinBridge: darwinBridge,
                sessionManager: sessionManager,
                userDefaults: appDefaults,
                processArguments: ["VoicePiAppTests"]
            )

            self.tempRoot = root
            self.sharedSuite = sharedSuite
            self.appDefaultsSuite = appDefaultsSuite
            self.appDefaults = appDefaults
            self.sharedDefaults = sharedDefaults
            self.ipcStore = ipcStore
            self.darwinBridge = darwinBridge
            self.historyStore = historyStore
            self.lexiconStore = lexiconStore
            self.audioController = audioController
            self.sessionManager = sessionManager
            self.appState = appState
        }

        func cleanup() {
            sessionManager.endWarmSession()
            VoicePiIntentRuntime.shared.unregisterHandler()
            UserDefaults(suiteName: sharedSuite)?.removePersistentDomain(forName: sharedSuite)
            UserDefaults(suiteName: appDefaultsSuite)?.removePersistentDomain(forName: appDefaultsSuite)
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - 1. Incoming URL Deep Links (voicepi://session/start, /session, /session/end)

    func testHandleIncomingURLArmsWarmStandbyAndRaisesReturnBanner() async throws {
        var config = VoicePiSharedConfig()
        config.warmSession.showLiveActivity = false
        let harness = try Harness(initialConfig: config, onboardingAlreadyCompleted: true)
        defer { harness.cleanup() }

        harness.appState.selectedTab = .settings
        harness.appState.showOnboardingSheet = true
        XCTAssertFalse(harness.appState.showReturnToPreviousAppBanner)

        let startURL = try XCTUnwrap(URL(string: "voicepi://session/start"))
        harness.appState.handleIncomingURL(startURL)

        XCTAssertEqual(harness.appState.selectedTab, .session)
        XCTAssertFalse(harness.appState.showOnboardingSheet)
        XCTAssertTrue(harness.appState.showReturnToPreviousAppBanner)

        // Wait for the spawned @MainActor Task inside handleIncomingURL to arm standby.
        for _ in 0..<40 where harness.sessionManager.snapshot.phase != .standby {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(harness.sessionManager.snapshot.phase, .standby)
        XCTAssertTrue(harness.sessionManager.isWarmActive)
        XCTAssertTrue(harness.audioController.snapshot.isWarmActive)

        // Ending via voicepi://session/end clears the return banner and deactivates warm session.
        let endURL = try XCTUnwrap(URL(string: "voicepi://session/end"))
        harness.appState.handleIncomingURL(endURL)
        XCTAssertFalse(harness.appState.showReturnToPreviousAppBanner)
        XCTAssertEqual(harness.sessionManager.snapshot.phase, .inactive)

        // Tapping Live Activity (voicepi://session) focuses Session Hub without raising cold-start banner.
        harness.appState.selectedTab = .history
        let focusURL = try XCTUnwrap(URL(string: "voicepi://session"))
        harness.appState.handleIncomingURL(focusURL)
        XCTAssertEqual(harness.appState.selectedTab, .session)
        XCTAssertFalse(harness.appState.showReturnToPreviousAppBanner)
    }

    // MARK: - 2. Profile Library CRUD & 5-Slot Active Set Assignment

    func testProfileLibraryCRUDAndFiveSlotAssignment() throws {
        let harness = try Harness(onboardingAlreadyCompleted: true)
        defer { harness.cleanup() }

        let state = harness.appState
        let initialCount = state.config.profiles.count
        XCTAssertEqual(state.config.keyboardActiveProfileIDs.count, 5)
        XCTAssertEqual(state.firstEmptySlotIndex(), 1)

        // Blank title is ignored safely.
        state.createProfile(title: "   ", promptBody: "Ignored")
        XCTAssertEqual(state.config.profiles.count, initialCount)

        // Create and assign directly into slot 1.
        state.createProfile(
            title: "  学术中译英  ",
            promptBody: "  Translate into crisp academic English.  ",
            assignSlotIndex: 1
        )
        XCTAssertEqual(state.config.profiles.count, initialCount + 1)

        let created = try XCTUnwrap(state.config.profiles.first(where: { $0.title == "学术中译英" }))
        XCTAssertEqual(created.promptBody, "Translate into crisp academic English.")
        XCTAssertEqual(state.slotIndex(for: created.id), 1)
        XCTAssertEqual(state.occupiedKeyboardSlotCount, 2)
        XCTAssertEqual(state.firstEmptySlotIndex(), 2)

        // Select slot 1 -> active profile updates and broadcasts configChanged.
        state.selectActiveSlot(1)
        XCTAssertEqual(state.config.activeProfile?.id, created.id)
        XCTAssertTrue(harness.darwinBridge.postedNames.contains(VoicePiDarwinNotificationName.configChanged))

        // Update profile body.
        var edited = created
        edited.title = "科研论文润色"
        edited.promptBody = "Preserve LaTeX and Greek notation."
        state.updateProfile(edited)
        XCTAssertEqual(
            state.config.profiles.first(where: { $0.id == created.id })?.title,
            "科研论文润色"
        )

        // Reassign to slot 4 and remove from slot 4.
        state.assignProfile(id: created.id, toSlot: 4)
        XCTAssertEqual(state.slotIndex(for: created.id), 4)
        state.removeProfileFromSlot(4)
        XCTAssertNil(state.slotIndex(for: created.id))

        // Delete all profiles -> AppState restores .builtInDefault in slot 0 so library is never empty.
        let allIDs = state.config.profiles.map(\.id)
        for id in allIDs {
            state.deleteProfile(id: id)
        }
        XCTAssertEqual(state.config.profiles.count, 1)
        XCTAssertEqual(state.config.profiles.first?.id, PromptProfile.builtInDefault.id)
        XCTAssertEqual(state.slotIndex(for: PromptProfile.builtInDefault.id), 0)
        XCTAssertEqual(state.config.selectedKeyboardActiveIndex, 0)
    }

    // MARK: - 3. Onboarding Completion & Default LLM Refinement OFF Guard

    func testOnboardingCompletionAndDefaultLLMRefinementOffGuard() throws {
        // Even if persisted defaults had refinement enabled with an empty key, AppState forces it OFF.
        var initialConfig = VoicePiSharedConfig()
        initialConfig.asrConfig.apiKey = ""
        initialConfig.refinementConfig.enabled = true
        initialConfig.refinementConfig.apiKey = "   "

        let harness = try Harness(
            initialConfig: initialConfig,
            onboardingAlreadyCompleted: false
        )
        defer { harness.cleanup() }

        let state = harness.appState
        XCTAssertFalse(state.config.refinementConfig.enabled, "Refinement must default OFF when API key is blank")
        XCTAssertFalse(state.config.refinementConfig.isEffectivelyActive)
        XCTAssertFalse(state.hasCompletedOnboarding)
        XCTAssertTrue(state.showOnboardingSheet, "Unconfigured first launch must present onboarding sheet")

        state.completeOnboarding()
        XCTAssertTrue(state.hasCompletedOnboarding)
        XCTAssertFalse(state.showOnboardingSheet)
        XCTAssertTrue(harness.appDefaults.bool(forKey: "voicepi.ios.hasCompletedOnboarding.v2"))

        state.reopenOnboarding()
        XCTAssertTrue(state.showOnboardingSheet)
    }

    // MARK: - 4. 20-Day Heatmap Bucketing

    func testTwentyDayHeatmapBucketingAggregatesAndNormalizesIntensity() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let referenceDate = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 6, day: 20, hour: 15, minute: 30))
        )
        let todayStart = calendar.startOfDay(for: referenceDate)

        func makeDate(daysAgo: Int, hour: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: todayStart)!
            return calendar.date(byAdding: .hour, value: hour, to: day)!
        }

        var entries: [HistoryEntry] = []
        // Today (index 19): 4 entries (max -> level 4)
        for h in [9, 10, 11, 14] {
            entries.append(HistoryEntry(text: "today-\(h)", createdAt: makeDate(daysAgo: 0, hour: h)))
        }
        // 3 days ago (index 16): 2 entries (ratio 0.5 -> level 2)
        entries.append(HistoryEntry(text: "d3-a", createdAt: makeDate(daysAgo: 3, hour: 8)))
        entries.append(HistoryEntry(text: "d3-b", createdAt: makeDate(daysAgo: 3, hour: 18)))
        // 19 days ago (index 0, oldest inside window): 1 entry (ratio 0.25 -> level 1)
        entries.append(HistoryEntry(text: "d19", createdAt: makeDate(daysAgo: 19, hour: 12)))
        // 25 days ago (outside 20-day window): must be excluded
        entries.append(HistoryEntry(text: "outside", createdAt: makeDate(daysAgo: 25, hour: 12)))

        let buckets = AppState.buildTwentyDayBuckets(
            from: entries,
            endingAt: referenceDate,
            calendar: calendar
        )

        XCTAssertEqual(buckets.count, 20)
        XCTAssertEqual(buckets.first?.date, calendar.date(byAdding: .day, value: -19, to: todayStart))
        XCTAssertEqual(buckets.last?.date, todayStart)

        XCTAssertEqual(buckets[0].count, 1)
        XCTAssertEqual(buckets[0].intensityLevel, 1)

        XCTAssertEqual(buckets[16].count, 2)
        XCTAssertEqual(buckets[16].intensityLevel, 2)

        XCTAssertEqual(buckets[19].count, 4)
        XCTAssertEqual(buckets[19].intensityLevel, 4)

        // Empty day has count 0 and intensityLevel 0.
        XCTAssertEqual(buckets[10].count, 0)
        XCTAssertEqual(buckets[10].intensityLevel, 0)

        // Total count across all 20 buckets equals strictly in-window entries (4 + 2 + 1 = 7).
        XCTAssertEqual(buckets.reduce(0) { $0 + $1.count }, 7)
    }

    // MARK: - 5. ASR Provider Switching Hygiene

    func testSwitchASRProviderPreservesCredentialsAndSnapsDefaults() throws {
        var initial = VoicePiSharedConfig()
        initial.asrConfig = ASRConfig(
            provider: .openAICompatible,
            baseURL: ASRProvider.openAICompatible.defaultBaseURL,
            apiKey: "sk-preserved-key",
            model: ASRProvider.openAICompatible.defaultModel,
            volcengineAppID: "volc-app-99"
        )

        let harness = try Harness(initialConfig: initial, onboardingAlreadyCompleted: true)
        defer { harness.cleanup() }

        let state = harness.appState
        state.switchASRProvider(to: .aliyun)

        XCTAssertEqual(state.config.asrConfig.provider, .aliyun)
        XCTAssertEqual(state.config.asrConfig.apiKey, "sk-preserved-key")
        XCTAssertEqual(state.config.asrConfig.volcengineAppID, "volc-app-99")
        XCTAssertEqual(state.config.asrConfig.baseURL, ASRProvider.aliyun.defaultBaseURL)
        XCTAssertEqual(state.config.asrConfig.model, ASRProvider.aliyun.defaultModel)
        XCTAssertEqual(state.asrVerification, .unverified)

        state.switchASRProvider(to: .volcengine)
        XCTAssertEqual(state.config.asrConfig.provider, .volcengine)
        XCTAssertEqual(state.config.asrConfig.baseURL, ASRProvider.volcengine.defaultBaseURL)
        XCTAssertEqual(state.config.asrConfig.model, ASRProvider.volcengine.defaultModel)
        XCTAssertEqual(state.config.asrConfig.apiKey, "sk-preserved-key")
        XCTAssertEqual(state.config.asrConfig.volcengineAppID, "volc-app-99")
    }
}
