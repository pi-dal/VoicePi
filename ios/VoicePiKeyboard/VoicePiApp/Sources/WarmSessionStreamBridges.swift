import Foundation
import os
import VoicePiCore

// MARK: - Injectable Mock / Simulated Audio Backend

/// Deterministic injectable audio capture backend for unit tests and UI previews.
public final class SimulatedAudioCaptureController: WarmAudioCaptureControlling, @unchecked Sendable {
    public struct StateSnapshot: Equatable, Sendable {
        public var isWarmActive: Bool = false
        public var isGateOpen: Bool = false
        public var lastAllowBluetoothHFP: Bool? = nil
        public var startCount: Int = 0
        public var resumeCount: Int = 0
        public var reconfigureCount: Int = 0
        public var deactivateCount: Int = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: StateSnapshot())
    private let callbacksBox = OSAllocatedUnfairLock<WarmAudioCaptureCallbacks?>(initialState: nil)
    private let pendingTailBox = OSAllocatedUnfairLock<Data>(initialState: Data())

    public init() {}

    public var isSimulated: Bool { true }

    public var snapshot: StateSnapshot {
        state.withLock { $0 }
    }

    public func startWarmStandby(
        allowBluetoothHFP: Bool,
        callbacks: WarmAudioCaptureCallbacks
    ) throws {
        callbacksBox.withLock { $0 = callbacks }
        pendingTailBox.withLock { $0.removeAll(keepingCapacity: false) }
        state.withLock { current in
            current.isWarmActive = true
            current.isGateOpen = false
            current.lastAllowBluetoothHFP = allowBluetoothHFP
            current.startCount += 1
        }
    }

    /// Queues a simulated partial (< 100 ms) tail chunk that flushes synchronously when
    /// `setRecordingGate(open: false)` is called (used by unit tests verifying Critical #2).
    public func stagePendingTailPCM(_ chunk: Data) {
        pendingTailBox.withLock { $0.append(chunk) }
    }

    public func setRecordingGate(open: Bool) {
        state.withLock { $0.isGateOpen = open }
        if !open {
            let tail = pendingTailBox.withLock { data -> Data in
                let copy = data
                data.removeAll(keepingCapacity: false)
                return copy
            }
            if !tail.isEmpty {
                let cb = callbacksBox.withLock { $0 }
                cb?.onPCMChunk(tail)
            }
        }
    }

    public func resumeWarmStandby(allowBluetoothHFP: Bool) throws {
        state.withLock { current in
            current.isWarmActive = true
            current.isGateOpen = false
            current.lastAllowBluetoothHFP = allowBluetoothHFP
            current.resumeCount += 1
        }
    }

    public func reconfigureSession(allowBluetoothHFP: Bool) throws {
        state.withLock { current in
            current.lastAllowBluetoothHFP = allowBluetoothHFP
            current.reconfigureCount += 1
        }
    }

    public func deactivate() {
        callbacksBox.withLock { $0 = nil }
        pendingTailBox.withLock { $0.removeAll(keepingCapacity: false) }
        state.withLock { current in
            current.isWarmActive = false
            current.isGateOpen = false
            current.deactivateCount += 1
        }
    }

    public func emitLevels(_ levels: [Float]) {
        let cb = callbacksBox.withLock { $0 }
        cb?.onAudioLevels(levels)
    }

    public func emitPCMChunk(_ chunk: Data) {
        let cb = callbacksBox.withLock { $0 }
        cb?.onPCMChunk(chunk)
    }

    public func emitSessionEvent(_ event: WarmAudioSessionEvent) {
        let cb = callbacksBox.withLock { $0 }
        cb?.onSessionEvent(event)
    }
}

// MARK: - Lock-Protected Synchronous ASR Stream Box (Critical #2)

/// Holds the live `ASRStream` inside an `OSAllocatedUnfairLock` so realtime audio callbacks
/// and synchronous tail flushes deliver PCM chunks directly to thread-safe
/// `ASRStream.sendAudioChunk(_:)` with zero MainActor hop.
final class ActiveASRStreamBox: Sendable {
    private let lock = OSAllocatedUnfairLock<ASRStream?>(initialState: nil)

    var stream: ASRStream? {
        get { lock.withLock { $0 } }
        set { lock.withLock { $0 = newValue } }
    }

    func sendAudioChunk(_ chunk: Data) {
        let current = lock.withLock { $0 }
        current?.sendAudioChunk(chunk)
    }

    func takeAndCancel() {
        let current = lock.withLock { stream -> ASRStream? in
            let prev = stream
            stream = nil
            return prev
        }
        current?.cancel()
    }
}

// MARK: - ASR & Refinement Delegate Bridges (Swift 6 Strict Concurrency)

final class ASRStreamBridge: ASRStreamDelegate {
    private let generation: UInt64
    private let onPartial: @Sendable (String, UInt64) -> Void
    private let onFinal: @Sendable (String, UInt64) -> Void
    private let onError: @Sendable (String, String, UInt64) -> Void

    init(
        generation: UInt64,
        onPartial: @escaping @Sendable (String, UInt64) -> Void,
        onFinal: @escaping @Sendable (String, UInt64) -> Void,
        onError: @escaping @Sendable (String, String, UInt64) -> Void
    ) {
        self.generation = generation
        self.onPartial = onPartial
        self.onFinal = onFinal
        self.onError = onError
    }

    func asrStream(_ stream: ASRStream, didReceivePartialText text: String) {
        onPartial(text, generation)
    }

    func asrStream(_ stream: ASRStream, didReceiveFinalText text: String) {
        onFinal(text, generation)
    }

    func asrStream(_ stream: ASRStream, didFailWithError error: Error) {
        onError("asr_error", error.localizedDescription, generation)
    }
}

final class RefinementStreamBridge: RefinementStreamDelegate {
    private let generation: UInt64
    private let onFinish: @Sendable (String, UInt64) -> Void
    private let onError: @Sendable (String, String, UInt64) -> Void

    init(
        generation: UInt64,
        onFinish: @escaping @Sendable (String, UInt64) -> Void,
        onError: @escaping @Sendable (String, String, UInt64) -> Void
    ) {
        self.generation = generation
        self.onFinish = onFinish
        self.onError = onError
    }

    func refinementStream(_ stream: RefinementStream, didReceiveText text: String) {
        _ = text
    }

    func refinementStream(_ stream: RefinementStream, didFinishWithText text: String) {
        onFinish(text, generation)
    }

    func refinementStream(_ stream: RefinementStream, didFailWithError error: Error) {
        onError("refinement_error", error.localizedDescription, generation)
    }
}

// MARK: - Swift 6 Nonisolated Teardown Cancellation Bag

final class SessionCancellationBag: Sendable {
    private struct Box: @unchecked Sendable {
        var commandToken: DarwinNotificationToken?
        var heartbeatTask: Task<Void, Never>?
    }

    private let lock = OSAllocatedUnfairLock(initialState: Box())

    var hasCommandToken: Bool {
        lock.withLock { $0.commandToken != nil }
    }

    func setCommandToken(_ token: DarwinNotificationToken) {
        let old = lock.withLock { box -> DarwinNotificationToken? in
            let prev = box.commandToken
            box.commandToken = token
            return prev
        }
        old?.invalidate()
    }

    func setHeartbeatTask(_ task: Task<Void, Never>?) {
        let old = lock.withLock { box -> Task<Void, Never>? in
            let prev = box.heartbeatTask
            box.heartbeatTask = task
            return prev
        }
        old?.cancel()
    }

    deinit {
        let (token, task) = lock.withLock { box -> (DarwinNotificationToken?, Task<Void, Never>?) in
            let pair = (box.commandToken, box.heartbeatTask)
            box.commandToken = nil
            box.heartbeatTask = nil
            return pair
        }
        token?.invalidate()
        task?.cancel()
    }
}

// MARK: - Commit Side-Effect Recorder

/// Persists each committed dictation into `HistoryStore`, updates `SharedProfileDefaults`
/// usage statistics, and refreshes `SharedLexiconStore(.voiceHistory)` asynchronously.
struct WarmSessionCommitRecorder: Sendable {
    let sharedDefaults: SharedProfileDefaults
    let historyStore: HistoryStore?
    let lexiconStore: SharedLexiconStore
    let darwinBridge: any DarwinNotificationBridging

    func recordCommit(text: String, durationSeconds: Double) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let clampedDuration = max(0, durationSeconds)
        let durationMs = Int((clampedDuration * 1000).rounded())

        sharedDefaults.incrementCommitCount()
        sharedDefaults.recordRecording(audioSeconds: clampedDuration)

        guard let historyStore else { return }
        try? historyStore.appendEntry(
            text: trimmed,
            recordingDurationMilliseconds: durationMs
        )

        let store = historyStore
        let lexicon = lexiconStore
        let bridge = darwinBridge
        Task.detached(priority: .utility) {
            guard let document = try? store.loadHistory() else { return }
            let inputs = document.entries.map { ($0.text, $0.createdAt) }
            let threshold = inputs.count >= 10 ? VoicePhraseExtractor.minFrequency : 1
            let extracted = VoicePhraseExtractor.buildLexiconEntries(
                fromHistoryEntries: inputs,
                minFrequency: threshold,
                source: .voiceHistory
            )
            if !extracted.isEmpty {
                lexicon.replaceSource(.voiceHistory, with: extracted)
                bridge.post(VoicePiDarwinNotificationName.configChanged)
            }
        }
    }
}
