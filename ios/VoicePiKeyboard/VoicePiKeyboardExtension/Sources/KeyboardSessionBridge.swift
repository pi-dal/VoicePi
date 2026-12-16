import Foundation
import Observation
import UIKit
import VoicePiCore

// MARK: - Keyboard Session Bridge

/// `@MainActor @Observable` coordinator bridging App Group IPC, Darwin notifications,
/// shared profiles/lexicon, four-mode typing state, and `textDocumentProxy` actions.
///
/// Strictly zero audio hardware APIs and zero network / WebSocket calls.
@MainActor
@Observable
final class KeyboardSessionBridge {

    // MARK: - Constants

    static let heartbeatMaxAge: TimeInterval = 6.0
    static let commitFreshnessMaxAge: TimeInterval = 30.0
    static let heartbeatCheckIntervalSeconds: Double = 2.0
    static let doubleSpaceWindowSeconds: TimeInterval = 0.45
    static let maxUserHistoryEntries = 300
    private static let coldStartURL = URL(string: "voicepi://session/start")!

    // MARK: - Observable State

    var sessionSnapshot: VoicePiSessionSnapshot = .inactive
    var isWarmAlive: Bool = false
    var isVoiceOverlayVisible: Bool = false
    var hasFullAccess: Bool = false
    var needsInputModeSwitchKey: Bool = false
    var returnKeyType: UIReturnKeyType = .default

    var modeController = KeyboardModeController(initialMode: .chinesePinyin)
    var preferences = KeyboardTypingPreferences()

    var activeProfileSlots: [ActiveProfileSlot] = [
        ActiveProfileSlot(index: 0, profile: .builtInDefault),
    ]
    var selectedProfileID: String? = PromptProfile.builtInDefault.id
    var activeProfileTitle: String = PromptProfile.builtInDefault.title

    var composingBuffer: String = ""
    var englishComposingWord: String = ""
    var candidates: [KeyboardCandidate] = []

    var postCommitBanner: PostCommitUndoBanner?
    var inlineNotice: KeyboardInlineNotice?

    private(set) var lastCommittedSequenceID: UInt64 = 0

    // MARK: - Host / Proxy Callbacks

    @ObservationIgnored var onInsertText: ((String) -> Void)?
    @ObservationIgnored var onDeleteBackward: ((Int) -> Void)?
    @ObservationIgnored var onAdvanceInputMode: (() -> Void)?
    @ObservationIgnored var onAttachInputModeListTarget: ((UIButton) -> Void)?
    @ObservationIgnored var onOpenHostApp: ((URL) -> Bool)?
    @ObservationIgnored var onHeightNeedsUpdate: ((Bool) -> Void)?
    @ObservationIgnored var documentContextBeforeInput: (() -> String?)?

    // MARK: - Dependencies & Runtime Handles (internal for +Typing extension)

    @ObservationIgnored let ipcStore: AppGroupIPCStore
    @ObservationIgnored let darwinBridge: any DarwinNotificationBridging
    @ObservationIgnored let profileDefaults: SharedProfileDefaults
    @ObservationIgnored let lexiconStore: SharedLexiconStore
    @ObservationIgnored let textChecker = UITextChecker()

    @ObservationIgnored var pinyinEngine: PinyinCandidateEngine?
    @ObservationIgnored var lexiconEntries: [SharedLexiconEntry] = []
    @ObservationIgnored var lastSpaceTapTime: TimeInterval?

    @ObservationIgnored private var impactGenerator: UIImpactFeedbackGenerator?
    @ObservationIgnored private var stateObserverToken: DarwinNotificationToken?
    @ObservationIgnored private var configObserverToken: DarwinNotificationToken?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var undoExpirationTask: Task<Void, Never>?
    @ObservationIgnored private var noticeExpirationTask: Task<Void, Never>?
    @ObservationIgnored private var lastReportedShowsPinyinStrip = false
    @ObservationIgnored private var lastSeenSessionInstanceID: UUID?
    @ObservationIgnored private var awaitingStartConfirmation = false
    @ObservationIgnored private var optimisticBaseGeneration: UInt64 = 0
    @ObservationIgnored private var optimisticStartTimestamp: TimeInterval = 0

    // MARK: - Init

    init(
        ipcStore: AppGroupIPCStore = AppGroupIPCStore(),
        darwinBridge: any DarwinNotificationBridging = DarwinNotificationBridge.shared,
        profileDefaults: SharedProfileDefaults = SharedProfileDefaults(),
        lexiconStore: SharedLexiconStore = SharedLexiconStore()
    ) {
        self.ipcStore = ipcStore
        self.darwinBridge = darwinBridge
        self.profileDefaults = profileDefaults
        self.lexiconStore = lexiconStore
    }

    // MARK: - Derived Presentation Properties

    var showsPinyinStrip: Bool {
        !isVoiceOverlayVisible
            && modeController.currentMode == .chinesePinyin
            && !composingBuffer.isEmpty
    }

    var segmentedPinyinDisplay: String {
        PinyinSegmenter.displayString(for: composingBuffer)
    }

    var hasLexiconHit: Bool {
        candidates.first?.badge == .lexicon
    }

    var isChineseLayoutActive: Bool {
        modeController.effectiveLanguageMode == .chinesePinyin
    }

    var returnKeyLabel: String {
        let english = modeController.effectiveLanguageMode == .english
        switch returnKeyType {
        case .send:
            return english ? "Send" : "发送"
        case .search:
            return english ? "Search" : "搜索"
        case .go:
            return english ? "Go" : "前往"
        case .done:
            return english ? "Done" : "完成"
        case .next:
            return english ? "Next" : "下一项"
        case .join:
            return english ? "Join" : "加入"
        case .route:
            return english ? "Route" : "路线"
        case .continue:
            return english ? "Continue" : "继续"
        default:
            return english ? "return" : "换行"
        }
    }

    var providerShortName: String {
        switch sessionSnapshot.provider {
        case .aliyun:
            return "阿里云实时"
        case .volcengine:
            return "火山实时"
        case .openAICompatible:
            return "OpenAI 语音"
        }
    }

    var formattedElapsedDuration: String {
        let totalSeconds = max(0, Int(sessionSnapshot.elapsedSeconds.rounded(.down)))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    var preservedPartialTextOnFailure: String? {
        guard sessionSnapshot.phase == .failed else { return nil }
        let candidate = !sessionSnapshot.partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? sessionSnapshot.partialText
            : sessionSnapshot.rawText
        return candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : candidate
    }

    // MARK: - Lifecycle Monitoring

    func startMonitoring() {
        reloadSharedConfig()
        reloadLexicon()
        refreshSessionState()

        if stateObserverToken == nil {
            stateObserverToken = darwinBridge.observe(VoicePiDarwinNotificationName.stateChanged) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.refreshSessionState()
                }
            }
        }

        if configObserverToken == nil {
            configObserverToken = darwinBridge.observe(VoicePiDarwinNotificationName.configChanged) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.reloadSharedConfig()
                    self?.reloadLexicon()
                }
            }
        }

        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.heartbeatCheckIntervalSeconds))
                guard !Task.isCancelled else { break }
                self?.refreshSessionState()
            }
        }
    }

    func stopMonitoring() {
        stateObserverToken?.invalidate()
        stateObserverToken = nil
        configObserverToken?.invalidate()
        configObserverToken = nil

        heartbeatTask?.cancel()
        heartbeatTask = nil
        undoExpirationTask?.cancel()
        undoExpirationTask = nil
        noticeExpirationTask?.cancel()
        noticeExpirationTask = nil
    }

    // MARK: - Shared Config & Lexicon Sync

    func reloadSharedConfig() {
        let config = profileDefaults.sharedConfig
        preferences = config.keyboardPreferences
        modeController.autoRevertGreekAfterSingleChar = preferences.autoRevertGreekAfterSingleChar

        let slots = config.keyboardActiveProfiles.compactMap { entry -> ActiveProfileSlot? in
            guard let profile = entry.profile else { return nil }
            return ActiveProfileSlot(index: entry.index, profile: profile)
        }
        activeProfileSlots = slots.isEmpty
            ? [ActiveProfileSlot(index: 0, profile: .builtInDefault)]
            : slots

        if let active = config.activeProfile {
            selectedProfileID = active.id
            activeProfileTitle = active.title
        } else if let first = activeProfileSlots.first {
            selectedProfileID = first.profile.id
            activeProfileTitle = first.profile.title
        }
    }

    func reloadLexicon() {
        lexiconEntries = lexiconStore.loadLexicon()
        if modeController.currentMode == .chinesePinyin && !composingBuffer.isEmpty {
            refreshPinyinCandidates()
        }
    }

    // MARK: - IPC Session State & Idempotent Single-Commit

    func refreshSessionState() {
        let snapshot = ipcStore.readSessionOrInactive()
        let now = Date().timeIntervalSince1970
        let warmAlive = snapshot.isWarmAlive(now: now, maxAge: Self.heartbeatMaxAge)

        if snapshot.sessionInstanceID != VoicePiSessionSnapshot.legacySessionInstanceID {
            if let previousInstanceID = lastSeenSessionInstanceID,
               previousInstanceID != snapshot.sessionInstanceID {
                lastCommittedSequenceID = 0
                awaitingStartConfirmation = false
            }
            lastSeenSessionInstanceID = snapshot.sessionInstanceID
        }

        if awaitingStartConfirmation {
            let hostAdvanced = snapshot.generation > optimisticBaseGeneration || snapshot.phase != .standby
            let timedOut = (now - optimisticStartTimestamp) >= 3.0
            if hostAdvanced || timedOut {
                awaitingStartConfirmation = false
            } else {
                // Keep optimistic `.recording` visible while Host App finishes processing `.startRecording`.
                isWarmAlive = warmAlive
                return
            }
        }

        sessionSnapshot = snapshot
        isWarmAlive = warmAlive

        if warmAlive, let profileID = snapshot.activeProfileID,
           let matched = activeProfileSlots.first(where: { $0.profile.id == profileID }) {
            selectedProfileID = matched.profile.id
            activeProfileTitle = matched.profile.title
        }

        if warmAlive && inlineNotice == .coldStartHint {
            clearInlineNotice()
        }

        if snapshot.hasUncommittedResult(lastCommittedSequenceID: lastCommittedSequenceID),
           (now - snapshot.heartbeatAt) < Self.commitFreshnessMaxAge {
            commitVoiceResult(from: snapshot)
            return
        }

        switch snapshot.phase {
        case .recording, .finalizing, .refining, .refinementFailed:
            if warmAlive {
                setVoiceOverlayVisible(true)
            }
        case .inactive:
            if isVoiceOverlayVisible {
                setVoiceOverlayVisible(false)
            }
        case .standby, .readyToCommit, .failed:
            break
        }
    }

    private func commitVoiceResult(from snapshot: VoicePiSessionSnapshot) {
        lastCommittedSequenceID = snapshot.sequenceID
        awaitingStartConfirmation = false

        flushComposingBufferIfNeeded()
        englishComposingWord = ""
        candidates = []

        onInsertText?(snapshot.finalText)
        triggerLightHaptic()

        let banner = PostCommitUndoBanner(
            sequenceID: snapshot.sequenceID,
            insertedLength: snapshot.finalText.count,
            rawText: snapshot.rawText,
            finalText: snapshot.finalText
        )
        presentPostCommitBanner(banner)

        sendCommand(VoicePiIPCCommand.ackCommit(sequenceID: snapshot.sequenceID))
        setVoiceOverlayVisible(false)
    }

    // MARK: - Voice Overlay & IPC Actions

    func handleVoiceButtonTap() {
        triggerLightHaptic()

        guard hasFullAccess else {
            presentInlineNotice(.fullAccessRequired, duration: 5.0)
            return
        }

        flushComposingBufferIfNeeded()
        refreshSessionState()

        if isWarmAlive {
            clearInlineNotice()
            optimisticBaseGeneration = sessionSnapshot.generation
            optimisticStartTimestamp = Date().timeIntervalSince1970
            awaitingStartConfirmation = true

            sendCommand(VoicePiIPCCommand.startRecording(profileID: selectedProfileID))

            var optimistic = sessionSnapshot
            optimistic.phase = .recording
            optimistic.partialText = ""
            optimistic.rawText = ""
            optimistic.finalText = ""
            optimistic.errorMessage = nil
            optimistic.elapsedSeconds = 0
            sessionSnapshot = optimistic
            setVoiceOverlayVisible(true)
        } else {
            _ = onOpenHostApp?(Self.coldStartURL)
            presentInlineNotice(.coldStartHint, duration: 6.0)
        }
    }

    func stopRecording() {
        triggerLightHaptic()
        let generation = awaitingStartConfirmation ? nil : sessionSnapshot.generation
        sendCommand(
            VoicePiIPCCommand.stopRecording(
                profileID: selectedProfileID,
                generation: generation
            )
        )
    }

    func cancelRecording() {
        triggerLightHaptic()
        let wasAwaitingStart = awaitingStartConfirmation
        awaitingStartConfirmation = false
        if wasAwaitingStart || (sessionSnapshot.phase != .inactive && sessionSnapshot.phase != .standby) {
            sendCommand(
                VoicePiIPCCommand(
                    action: .cancelRecording,
                    generation: wasAwaitingStart ? nil : sessionSnapshot.generation
                )
            )
        }
        setVoiceOverlayVisible(false)
    }

    func commitPreservedPartialOnFailure() {
        guard let preservedText = preservedPartialTextOnFailure else { return }
        triggerLightHaptic()
        awaitingStartConfirmation = false

        flushComposingBufferIfNeeded()
        englishComposingWord = ""
        candidates = []

        onInsertText?(preservedText)
        let banner = PostCommitUndoBanner(
            sequenceID: sessionSnapshot.sequenceID,
            insertedLength: preservedText.count,
            rawText: preservedText,
            finalText: preservedText
        )
        presentPostCommitBanner(banner)

        sendCommand(
            VoicePiIPCCommand(
                action: .cancelRecording,
                generation: sessionSnapshot.generation
            )
        )
        setVoiceOverlayVisible(false)
    }

    func useRaw() {
        triggerLightHaptic()
        sendCommand(
            VoicePiIPCCommand(
                action: .useRaw,
                generation: sessionSnapshot.generation
            )
        )
    }

    func retryRefinement() {
        triggerLightHaptic()
        sendCommand(
            VoicePiIPCCommand(
                action: .retryRefinement,
                generation: sessionSnapshot.generation
            )
        )
    }

    func selectProfile(id: String) {
        guard let slot = activeProfileSlots.first(where: { $0.profile.id == id }) else {
            return
        }
        triggerLightHaptic()
        selectedProfileID = slot.profile.id
        activeProfileTitle = slot.profile.title
        profileDefaults.markKeyboardActiveIndex(slot.index)

        if isWarmAlive {
            sendCommand(
                VoicePiIPCCommand(
                    action: .selectProfile,
                    profileID: slot.profile.id,
                    generation: sessionSnapshot.generation
                )
            )
        }
    }

    func cycleActiveProfile() {
        guard activeProfileSlots.count > 1 else { return }
        let currentIndex = activeProfileSlots.firstIndex(where: { $0.profile.id == selectedProfileID }) ?? 0
        let nextSlot = activeProfileSlots[(currentIndex + 1) % activeProfileSlots.count]
        selectProfile(id: nextSlot.profile.id)
    }

    func dismissVoiceOverlay() {
        if sessionSnapshot.phase == .recording || sessionSnapshot.phase == .finalizing {
            cancelRecording()
        } else {
            triggerLightHaptic()
            setVoiceOverlayVisible(false)
        }
    }

    // MARK: - Post-Commit Undo & Revert-to-Raw

    func undoLastVoiceCommit() {
        guard let banner = postCommitBanner else { return }
        triggerLightHaptic()
        if banner.insertedLength > 0 {
            onDeleteBackward?(banner.insertedLength)
        }
        clearPostCommitBanner()
    }

    func revertLastVoiceCommitToRaw() {
        guard let banner = postCommitBanner, banner.canRevertToRaw else { return }
        triggerLightHaptic()
        if banner.finalText.count > 0 {
            onDeleteBackward?(banner.finalText.count)
        }
        onInsertText?(banner.rawText)
        let updated = PostCommitUndoBanner(
            sequenceID: banner.sequenceID,
            insertedLength: banner.rawText.count,
            rawText: banner.rawText,
            finalText: banner.rawText
        )
        presentPostCommitBanner(updated)
    }

    // MARK: - Shared Internal Helpers

    func clearPostCommitBanner() {
        undoExpirationTask?.cancel()
        undoExpirationTask = nil
        postCommitBanner = nil
    }

    func clearInlineNotice() {
        noticeExpirationTask?.cancel()
        noticeExpirationTask = nil
        inlineNotice = nil
    }

    func notifyHeightChangeIfNeeded() {
        let current = showsPinyinStrip
        guard current != lastReportedShowsPinyinStrip else { return }
        lastReportedShowsPinyinStrip = current
        onHeightNeedsUpdate?(current)
    }

    func triggerLightHaptic() {
        guard preferences.hapticsEnabled else { return }
        if impactGenerator == nil {
            impactGenerator = UIImpactFeedbackGenerator(style: .light)
        }
        impactGenerator?.impactOccurred()
    }

    private func sendCommand(_ command: VoicePiIPCCommand) {
        do {
            try ipcStore.enqueueCommand(command)
            darwinBridge.post(VoicePiDarwinNotificationName.command)
        } catch {
            presentInlineNotice(.info("无法写入共享容器，请检查完全访问权限"), duration: 4.0)
        }
    }

    private func setVoiceOverlayVisible(_ visible: Bool) {
        guard isVoiceOverlayVisible != visible else { return }
        isVoiceOverlayVisible = visible
        notifyHeightChangeIfNeeded()
    }

    private func presentPostCommitBanner(_ banner: PostCommitUndoBanner) {
        postCommitBanner = banner
        undoExpirationTask?.cancel()
        let windowSeconds = max(2.0, preferences.postCommitUndoWindowSeconds)
        undoExpirationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(windowSeconds))
            guard !Task.isCancelled else { return }
            self?.postCommitBanner = nil
        }
    }

    private func presentInlineNotice(_ notice: KeyboardInlineNotice, duration: Double) {
        inlineNotice = notice
        noticeExpirationTask?.cancel()
        noticeExpirationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            if self?.inlineNotice == notice {
                self?.inlineNotice = nil
            }
        }
    }
}
