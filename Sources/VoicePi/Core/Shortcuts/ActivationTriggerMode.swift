import Foundation

enum ActivationTriggerMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case tap
    case hold
    case doubleTap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tap:
            return "Tap"
        case .hold:
            return "Hold"
        case .doubleTap:
            return "Double-Tap"
        }
    }

    var shortDescription: String {
        switch self {
        case .tap:
            return "Press once to start, press again to paste"
        case .hold:
            return "Hold to speak, release to paste"
        case .doubleTap:
            return "Tap twice to start, tap once to paste"
        }
    }

    static let `default`: ActivationTriggerMode = .tap
}

enum ActivationTriggerAction: Equatable {
    case none
    case start
    case stop
    case discardListening
}

/// Deterministic state machine for activation shortcut trigger modes (`tap`, `hold`, `doubleTap`).
struct ActivationTriggerStateMachine {
    static let holdMinimumDurationSeconds: TimeInterval = 0.20
    static let doubleTapWindowSeconds: TimeInterval = 0.35
    static let doubleTapMaxHoldSeconds: TimeInterval = 0.40

    var mode: ActivationTriggerMode {
        didSet {
            if oldValue != mode {
                reset()
            }
        }
    }

    private var keyDownTimestamp: TimeInterval?
    private var lastTapReleaseTimestamp: TimeInterval?
    private var pressIsSecondTap = false
    private var chordInterrupted = false

    init(mode: ActivationTriggerMode = .default) {
        self.mode = mode
    }

    mutating func reset() {
        keyDownTimestamp = nil
        lastTapReleaseTimestamp = nil
        pressIsSecondTap = false
        chordInterrupted = false
    }

    mutating func handlePress(
        isSessionActive: Bool,
        now: TimeInterval
    ) -> ActivationTriggerAction {
        keyDownTimestamp = now
        chordInterrupted = false

        switch mode {
        case .tap:
            return isSessionActive ? .stop : .start
        case .hold:
            return isSessionActive ? .none : .start
        case .doubleTap:
            if isSessionActive {
                lastTapReleaseTimestamp = nil
                pressIsSecondTap = false
                return .stop
            }
            if let lastRelease = lastTapReleaseTimestamp,
               (now - lastRelease) <= Self.doubleTapWindowSeconds {
                pressIsSecondTap = true
            } else {
                pressIsSecondTap = false
            }
            return .none
        }
    }

    mutating func handleChordInterrupt(isSessionActive: Bool) -> ActivationTriggerAction {
        guard keyDownTimestamp != nil, !chordInterrupted else {
            return .none
        }
        chordInterrupted = true
        lastTapReleaseTimestamp = nil
        pressIsSecondTap = false
        if mode == .hold, isSessionActive {
            return .discardListening
        }
        return .none
    }

    mutating func handleRelease(
        isSessionActive: Bool,
        now: TimeInterval
    ) -> ActivationTriggerAction {
        let heldDuration = keyDownTimestamp.map { max(0, now - $0) } ?? 0
        keyDownTimestamp = nil

        if chordInterrupted {
            chordInterrupted = false
            return .none
        }

        switch mode {
        case .tap:
            return .none
        case .hold:
            guard isSessionActive else { return .none }
            return heldDuration < Self.holdMinimumDurationSeconds ? .discardListening : .stop
        case .doubleTap:
            guard !isSessionActive else { return .none }
            if pressIsSecondTap && heldDuration <= Self.doubleTapMaxHoldSeconds {
                lastTapReleaseTimestamp = nil
                pressIsSecondTap = false
                return .start
            }
            lastTapReleaseTimestamp = heldDuration <= Self.doubleTapMaxHoldSeconds ? now : nil
            pressIsSecondTap = false
            return .none
        }
    }
}
