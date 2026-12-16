import Foundation

// MARK: - Warm Session State Machine

/// Pure-Swift value-type state machine governing the Host App's background warm audio session.
///
/// Enforces:
/// - Monotonic `generation` guards so stale async ASR or refinement callbacks after `useRaw`,
///   `cancelRecording`, `fail`, or `deactivate` are strictly ignored.
/// - Monotonic `sequenceID` guards so duplicate or out-of-order commit acknowledgments are rejected.
/// - Safe `refinementFailed` recovery that preserves `rawText` without silently auto-committing.
/// - Bounded idle auto-sleep checks (`5 / 15 / 30 min`) for App Store 2.5.4 compliance.
public struct WarmSessionStateMachine: Equatable, Sendable {
    public private(set) var snapshot: VoicePiSessionSnapshot
    public private(set) var idleTimeout: WarmSessionIdleTimeout
    public private(set) var lastAcknowledgedSequenceID: UInt64

    public init(
        snapshot: VoicePiSessionSnapshot = .inactive,
        idleTimeout: WarmSessionIdleTimeout = .fifteenMinutes
    ) {
        self.snapshot = snapshot
        self.idleTimeout = idleTimeout
        self.lastAcknowledgedSequenceID = 0
    }

    /// Cold-restart initializer that begins cleanly in `.inactive` under a fresh `sessionInstanceID`
    /// while preserving monotonic `sequenceID` and `generation` counters from a persisted snapshot.
    public init(
        restoringFrom persistedSnapshot: VoicePiSessionSnapshot?,
        sessionInstanceID: UUID = UUID(),
        idleTimeout: WarmSessionIdleTimeout = .fifteenMinutes
    ) {
        let restoredGeneration = persistedSnapshot?.generation ?? 0
        let restoredSequenceID = persistedSnapshot?.sequenceID ?? 0
        self.snapshot = VoicePiSessionSnapshot(
            phase: .inactive,
            generation: restoredGeneration,
            sequenceID: restoredSequenceID,
            heartbeatAt: 0,
            sleepDeadlineAt: nil,
            activeProfileID: persistedSnapshot?.activeProfileID,
            provider: persistedSnapshot?.provider ?? .openAICompatible,
            sessionInstanceID: sessionInstanceID
        )
        self.idleTimeout = idleTimeout
        self.lastAcknowledgedSequenceID = restoredSequenceID
    }

    // MARK: - Lifecycle Transitions

    /// Enters `.standby`, bumps `generation`, and arms the finite idle auto-sleep deadline.
    @discardableResult
    public mutating func armStandby(
        now: TimeInterval,
        idleTimeout: WarmSessionIdleTimeout? = nil,
        activeProfileID: String? = nil,
        provider: ASRProvider? = nil
    ) -> Bool {
        if let idleTimeout {
            self.idleTimeout = idleTimeout
        }
        snapshot.generation += 1
        snapshot.phase = .standby
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = now + self.idleTimeout.seconds
        if let activeProfileID {
            snapshot.activeProfileID = activeProfileID
        }
        if let provider {
            snapshot.provider = provider
        }
        clearUtterancePayload()
        return true
    }

    /// Refreshes `heartbeatAt` while the session is active. Does not revive `.inactive` sessions
    /// and does not extend `sleepDeadlineAt`.
    @discardableResult
    public mutating func heartbeat(now: TimeInterval) -> Bool {
        guard snapshot.phase != .inactive else { return false }
        snapshot.heartbeatAt = now
        return true
    }

    /// Starts a new utterance recording. Ignores duplicate calls while already recording,
    /// finalizing, or refining.
    @discardableResult
    public mutating func startRecording(
        now: TimeInterval,
        activeProfileID: String? = nil,
        provider: ASRProvider? = nil
    ) -> Bool {
        switch snapshot.phase {
        case .recording, .finalizing, .refining:
            return false
        case .inactive, .standby, .refinementFailed, .readyToCommit, .failed:
            break
        }

        snapshot.generation += 1
        snapshot.phase = .recording
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = nil
        if let activeProfileID {
            snapshot.activeProfileID = activeProfileID
        }
        if let provider {
            snapshot.provider = provider
        }
        clearUtterancePayload()
        return true
    }

    /// Applies live streaming audio levels, elapsed duration, and partial transcript updates.
    @discardableResult
    public mutating func updateStreaming(
        partialText: String? = nil,
        levels: [Float]? = nil,
        elapsedSeconds: Double? = nil,
        firstPartialMs: Int? = nil,
        generation: UInt64? = nil,
        now: TimeInterval
    ) -> Bool {
        guard snapshot.phase == .recording else { return false }
        if let generation, generation != snapshot.generation {
            return false
        }
        snapshot.heartbeatAt = now
        if let partialText {
            snapshot.partialText = partialText
        }
        if let levels {
            snapshot.levels = VoicePiSessionSnapshot.normalizeLevels(levels)
        }
        if let elapsedSeconds {
            snapshot.elapsedSeconds = max(0, elapsedSeconds)
        }
        if let firstPartialMs, snapshot.firstPartialMs == nil {
            snapshot.firstPartialMs = firstPartialMs
        }
        return true
    }

    /// Stops microphone capture and enters `.finalizing` while waiting for the final ASR transcript.
    @discardableResult
    public mutating func finishRecording(
        now: TimeInterval,
        generation: UInt64? = nil
    ) -> Bool {
        guard snapshot.phase == .recording else { return false }
        if let generation, generation != snapshot.generation {
            return false
        }
        snapshot.phase = .finalizing
        snapshot.heartbeatAt = now
        snapshot.levels = VoicePiSessionSnapshot.defaultLevels
        return true
    }

    /// Receives the finalized raw ASR transcript.
    ///
    /// - Empty/whitespace-only transcripts safely return to `.standby` without bumping `sequenceID`.
    /// - When `shouldRefine == true`, enters `.refining` and waits for LLM refinement.
    /// - When `shouldRefine == false`, skips refinement and enters `.readyToCommit` with a new `sequenceID`.
    @discardableResult
    public mutating func receiveASRFinal(
        rawText: String,
        shouldRefine: Bool,
        generation: UInt64? = nil,
        now: TimeInterval
    ) -> Bool {
        guard snapshot.phase == .recording || snapshot.phase == .finalizing else {
            return false
        }
        if let generation, generation != snapshot.generation {
            return false
        }

        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            snapshot.generation += 1
            snapshot.phase = .standby
            snapshot.heartbeatAt = now
            snapshot.sleepDeadlineAt = now + idleTimeout.seconds
            clearUtterancePayload()
            return true
        }

        snapshot.rawText = rawText
        snapshot.partialText = rawText
        snapshot.levels = VoicePiSessionSnapshot.defaultLevels
        snapshot.heartbeatAt = now
        snapshot.errorCode = nil
        snapshot.errorMessage = nil

        if shouldRefine {
            snapshot.phase = .refining
            snapshot.finalText = ""
            snapshot.sleepDeadlineAt = nil
        } else {
            snapshot.phase = .readyToCommit
            snapshot.finalText = rawText
            snapshot.sequenceID += 1
            snapshot.sleepDeadlineAt = now + idleTimeout.seconds
        }
        return true
    }

    /// Applies a successful LLM refinement result if and only if the session is still `.refining`
    /// for the matching `generation`.
    @discardableResult
    public mutating func receiveRefinementSuccess(
        finalText: String,
        generation: UInt64,
        now: TimeInterval
    ) -> Bool {
        guard snapshot.phase == .refining, generation == snapshot.generation else {
            return false
        }

        let trimmed = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return receiveRefinementFailure(
                errorCode: "empty_refinement",
                errorMessage: "Refinement returned empty text.",
                generation: generation,
                now: now
            )
        }

        snapshot.phase = .readyToCommit
        snapshot.finalText = finalText
        snapshot.sequenceID += 1
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = now + idleTimeout.seconds
        snapshot.errorCode = nil
        snapshot.errorMessage = nil
        return true
    }

    /// Transitions `.refining` -> `.refinementFailed` while preserving `rawText` and NOT
    /// auto-committing. Stale failures with a mismatched `generation` are ignored.
    @discardableResult
    public mutating func receiveRefinementFailure(
        errorCode: String? = nil,
        errorMessage: String,
        generation: UInt64,
        now: TimeInterval
    ) -> Bool {
        guard snapshot.phase == .refining, generation == snapshot.generation else {
            return false
        }

        snapshot.phase = .refinementFailed
        snapshot.finalText = ""
        snapshot.errorCode = errorCode
        snapshot.errorMessage = errorMessage
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = now + idleTimeout.seconds
        return true
    }

    /// Commits `rawText` immediately from `.refining` or `.refinementFailed`.
    /// Bumps `generation` so any in-flight refinement callback arriving later is discarded.
    @discardableResult
    public mutating func useRaw(
        generation: UInt64? = nil,
        now: TimeInterval
    ) -> Bool {
        guard snapshot.phase == .refining || snapshot.phase == .refinementFailed else {
            return false
        }
        if let generation, generation != snapshot.generation {
            return false
        }
        guard !snapshot.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        snapshot.generation += 1
        snapshot.phase = .readyToCommit
        snapshot.finalText = snapshot.rawText
        snapshot.sequenceID += 1
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = now + idleTimeout.seconds
        snapshot.errorCode = nil
        snapshot.errorMessage = nil
        return true
    }

    /// Retries refinement from `.refinementFailed` using the preserved `rawText`.
    /// Bumps `generation` for the new refinement attempt.
    @discardableResult
    public mutating func retryRefinement(
        generation: UInt64? = nil,
        now: TimeInterval
    ) -> Bool {
        guard snapshot.phase == .refinementFailed else { return false }
        if let generation, generation != snapshot.generation {
            return false
        }
        guard !snapshot.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        snapshot.generation += 1
        snapshot.phase = .refining
        snapshot.finalText = ""
        snapshot.errorCode = nil
        snapshot.errorMessage = nil
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = nil
        return true
    }

    /// Acknowledges that the Keyboard Extension committed `sequenceID`, returning the Host App
    /// to `.standby` and resetting the idle sleep timer.
    @discardableResult
    public mutating func acknowledgeCommit(
        sequenceID: UInt64,
        now: TimeInterval
    ) -> Bool {
        guard snapshot.phase == .readyToCommit,
              sequenceID == snapshot.sequenceID,
              sequenceID > lastAcknowledgedSequenceID else {
            return false
        }

        lastAcknowledgedSequenceID = sequenceID
        snapshot.phase = .standby
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = now + idleTimeout.seconds
        clearUtterancePayload()
        return true
    }

    /// Cancels the active utterance or pending result and returns to `.standby`.
    /// Bumps `generation` so late ASR or refinement callbacks are ignored.
    @discardableResult
    public mutating func cancelRecording(
        generation: UInt64? = nil,
        now: TimeInterval
    ) -> Bool {
        guard snapshot.phase != .inactive && snapshot.phase != .standby else {
            return false
        }
        if let generation, generation != snapshot.generation {
            return false
        }

        snapshot.generation += 1
        snapshot.phase = .standby
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = now + idleTimeout.seconds
        clearUtterancePayload()
        return true
    }

    /// Records a fatal utterance/session error without tearing down the warm audio session.
    @discardableResult
    public mutating func fail(
        errorCode: String? = nil,
        errorMessage: String,
        generation: UInt64? = nil,
        now: TimeInterval
    ) -> Bool {
        guard snapshot.phase != .inactive else { return false }
        if let generation, generation != snapshot.generation {
            return false
        }

        snapshot.generation += 1
        snapshot.phase = .failed
        snapshot.errorCode = errorCode
        snapshot.errorMessage = errorMessage
        snapshot.levels = VoicePiSessionSnapshot.defaultLevels
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = now + idleTimeout.seconds
        return true
    }

    /// Tears down the warm session and enters `.inactive`.
    /// Preserves monotonic `generation` and `sequenceID` counters across reactivations.
    @discardableResult
    public mutating func deactivate(now: TimeInterval) -> Bool {
        guard snapshot.phase != .inactive else { return false }

        snapshot.generation += 1
        snapshot.phase = .inactive
        snapshot.heartbeatAt = now
        snapshot.sleepDeadlineAt = nil
        clearUtterancePayload()
        return true
    }

    /// Returns `true` when the warm session is idle/settled and has reached its finite
    /// `sleepDeadlineAt` window. Never triggers mid-recording, mid-finalizing, or mid-refining.
    public func shouldAutoSleep(now: TimeInterval) -> Bool {
        switch snapshot.phase {
        case .inactive, .recording, .finalizing, .refining:
            return false
        case .standby, .refinementFailed, .readyToCommit, .failed:
            guard let deadline = snapshot.sleepDeadlineAt else { return false }
            return now >= deadline
        }
    }

    // MARK: - Profile & Timeout Updates

    /// Updates the active profile ID reflected in the session snapshot.
    public mutating func selectProfile(_ profileID: String?, now: TimeInterval) {
        snapshot.activeProfileID = profileID
        if snapshot.phase != .inactive {
            snapshot.heartbeatAt = now
        }
    }

    /// Updates the configured idle timeout and adjusts any active sleep deadline.
    public mutating func updateIdleTimeout(_ timeout: WarmSessionIdleTimeout, now: TimeInterval) {
        self.idleTimeout = timeout
        if snapshot.sleepDeadlineAt != nil {
            snapshot.sleepDeadlineAt = now + timeout.seconds
        }
    }

    // MARK: - Helpers

    private mutating func clearUtterancePayload() {
        snapshot.levels = VoicePiSessionSnapshot.defaultLevels
        snapshot.elapsedSeconds = 0
        snapshot.partialText = ""
        snapshot.rawText = ""
        snapshot.finalText = ""
        snapshot.firstPartialMs = nil
        snapshot.errorCode = nil
        snapshot.errorMessage = nil
    }
}
