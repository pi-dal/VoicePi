import Foundation
import OSLog

struct RecordingLatencyTrace: Sendable, Equatable {
    enum Milestone: String, CaseIterable, Sendable {
        case recordingStarted = "recording_started_ms"
        case firstPartialReceived = "first_partial_ms"
        case stopRequested = "stop_requested_ms"
        case transcriptResolved = "transcript_resolved_ms"
        case refinementCompleted = "refinement_completed_ms"
        case injectionCompleted = "injection_completed_ms"
    }

    enum Outcome: Sendable, Equatable {
        case success
        case cancelled
        case failed(String)

        var label: String {
            switch self {
            case .success:
                return "success"
            case .cancelled:
                return "cancelled"
            case .failed:
                return "failed"
            }
        }

        var failureReason: String? {
            switch self {
            case .failed(let reason):
                let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            case .success, .cancelled:
                return nil
            }
        }
    }

    struct Measurement: Sendable, Equatable {
        let milestone: Milestone
        let milliseconds: Int
    }

    struct Report: Sendable, Equatable {
        let outcome: Outcome
        let totalMilliseconds: Int
        private let recordingStartedMs: Int
        private let firstPartialReceivedMs: Int
        private let stopRequestedMs: Int
        private let transcriptResolvedMs: Int
        private let refinementCompletedMs: Int
        private let injectionCompletedMs: Int

        init(
            outcome: Outcome,
            totalMilliseconds: Int,
            recordingStartedMs: Int = -1,
            firstPartialReceivedMs: Int = -1,
            stopRequestedMs: Int = -1,
            transcriptResolvedMs: Int = -1,
            refinementCompletedMs: Int = -1,
            injectionCompletedMs: Int = -1
        ) {
            self.outcome = outcome
            self.totalMilliseconds = totalMilliseconds
            self.recordingStartedMs = recordingStartedMs
            self.firstPartialReceivedMs = firstPartialReceivedMs
            self.stopRequestedMs = stopRequestedMs
            self.transcriptResolvedMs = transcriptResolvedMs
            self.refinementCompletedMs = refinementCompletedMs
            self.injectionCompletedMs = injectionCompletedMs
        }

        @inline(__always)
        func milliseconds(for milestone: Milestone) -> Int? {
            let raw: Int
            switch milestone {
            case .recordingStarted: raw = recordingStartedMs
            case .firstPartialReceived: raw = firstPartialReceivedMs
            case .stopRequested: raw = stopRequestedMs
            case .transcriptResolved: raw = transcriptResolvedMs
            case .refinementCompleted: raw = refinementCompletedMs
            case .injectionCompleted: raw = injectionCompletedMs
            }
            return raw >= 0 ? raw : nil
        }

        var measurements: [Measurement] {
            var result: [Measurement] = []
            result.reserveCapacity(6)
            if recordingStartedMs >= 0 {
                result.append(Measurement(milestone: .recordingStarted, milliseconds: recordingStartedMs))
            }
            if firstPartialReceivedMs >= 0 {
                result.append(Measurement(milestone: .firstPartialReceived, milliseconds: firstPartialReceivedMs))
            }
            if stopRequestedMs >= 0 {
                result.append(Measurement(milestone: .stopRequested, milliseconds: stopRequestedMs))
            }
            if transcriptResolvedMs >= 0 {
                result.append(Measurement(milestone: .transcriptResolved, milliseconds: transcriptResolvedMs))
            }
            if refinementCompletedMs >= 0 {
                result.append(Measurement(milestone: .refinementCompleted, milliseconds: refinementCompletedMs))
            }
            if injectionCompletedMs >= 0 {
                result.append(Measurement(milestone: .injectionCompleted, milliseconds: injectionCompletedMs))
            }
            return result
        }

        var summary: String {
            var result = String()
            result.reserveCapacity(128)
            result.append("recording_latency outcome=")
            result.append(outcome.label)
            result.append(" total_ms=")
            result.append(String(totalMilliseconds))
            if recordingStartedMs >= 0 {
                result.append(" recording_started_ms=")
                result.append(String(recordingStartedMs))
            }
            if firstPartialReceivedMs >= 0 {
                result.append(" first_partial_ms=")
                result.append(String(firstPartialReceivedMs))
            }
            if stopRequestedMs >= 0 {
                result.append(" stop_requested_ms=")
                result.append(String(stopRequestedMs))
            }
            if transcriptResolvedMs >= 0 {
                result.append(" transcript_resolved_ms=")
                result.append(String(transcriptResolvedMs))
            }
            if refinementCompletedMs >= 0 {
                result.append(" refinement_completed_ms=")
                result.append(String(refinementCompletedMs))
            }
            if injectionCompletedMs >= 0 {
                result.append(" injection_completed_ms=")
                result.append(String(injectionCompletedMs))
            }
            if let failureReason = outcome.failureReason {
                let escaped = failureReason.replacingOccurrences(of: "\"", with: "\\\"")
                result.append(" reason=\"")
                result.append(escaped)
                result.append("\"")
            }
            return result
        }
    }

    let originTimestamp: TimeInterval
    private var recordingStartedOffset: TimeInterval = -1
    private var firstPartialReceivedOffset: TimeInterval = -1
    private var stopRequestedOffset: TimeInterval = -1
    private var transcriptResolvedOffset: TimeInterval = -1
    private var refinementCompletedOffset: TimeInterval = -1
    private var injectionCompletedOffset: TimeInterval = -1
    private var maxOffset: TimeInterval = 0

    init(originTimestamp: TimeInterval) {
        self.originTimestamp = originTimestamp
    }

    init(now: TimeInterval = Self.currentTimestamp()) {
        self.init(originTimestamp: now)
    }

    var hasMarkedFirstPartial: Bool {
        firstPartialReceivedOffset >= 0
    }

    @inline(__always)
    mutating func mark(_ milestone: Milestone, at timestamp: TimeInterval) {
        let offset = max(0, timestamp - originTimestamp)
        switch milestone {
        case .recordingStarted:
            guard recordingStartedOffset < 0 else { return }
            recordingStartedOffset = offset
        case .firstPartialReceived:
            guard firstPartialReceivedOffset < 0 else { return }
            firstPartialReceivedOffset = offset
        case .stopRequested:
            guard stopRequestedOffset < 0 else { return }
            stopRequestedOffset = offset
        case .transcriptResolved:
            guard transcriptResolvedOffset < 0 else { return }
            transcriptResolvedOffset = offset
        case .refinementCompleted:
            guard refinementCompletedOffset < 0 else { return }
            refinementCompletedOffset = offset
        case .injectionCompleted:
            guard injectionCompletedOffset < 0 else { return }
            injectionCompletedOffset = offset
        }
        if offset > maxOffset {
            maxOffset = offset
        }
    }

    mutating func markNow(_ milestone: Milestone, now: TimeInterval = Self.currentTimestamp()) {
        mark(milestone, at: now)
    }

    @inline(__always)
    func report(
        outcome: Outcome,
        finishedAt timestamp: TimeInterval? = nil
    ) -> Report {
        let totalOffset: TimeInterval
        if let timestamp {
            totalOffset = max(0, timestamp - originTimestamp)
        } else {
            totalOffset = maxOffset
        }

        return Report(
            outcome: outcome,
            totalMilliseconds: Self.milliseconds(from: totalOffset),
            recordingStartedMs: recordingStartedOffset >= 0 ? Self.milliseconds(from: recordingStartedOffset) : -1,
            firstPartialReceivedMs: firstPartialReceivedOffset >= 0 ? Self.milliseconds(from: firstPartialReceivedOffset) : -1,
            stopRequestedMs: stopRequestedOffset >= 0 ? Self.milliseconds(from: stopRequestedOffset) : -1,
            transcriptResolvedMs: transcriptResolvedOffset >= 0 ? Self.milliseconds(from: transcriptResolvedOffset) : -1,
            refinementCompletedMs: refinementCompletedOffset >= 0 ? Self.milliseconds(from: refinementCompletedOffset) : -1,
            injectionCompletedMs: injectionCompletedOffset >= 0 ? Self.milliseconds(from: injectionCompletedOffset) : -1
        )
    }

    static func currentTimestamp() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private static func milliseconds(from seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }
}

protocol RecordingLatencyReporting {
    func report(_ report: RecordingLatencyTrace.Report)
}

enum RecordingLatencyLogPrivacy: Equatable {
    case `public`
    case `private`
}

protocol RecordingLatencyLogWriting {
    func log(summary: String, privacy: RecordingLatencyLogPrivacy)
}

struct OSLogRecordingLatencyWriter: RecordingLatencyLogWriting {
    private let logger: Logger

    init(logger: Logger = Logger(subsystem: "VoicePi", category: "Performance")) {
        self.logger = logger
    }

    func log(summary: String, privacy: RecordingLatencyLogPrivacy) {
        switch privacy {
        case .public:
            logger.log("\(summary, privacy: .public)")
        case .private:
            logger.log("\(summary, privacy: .private)")
        }
    }
}

struct UnifiedLogRecordingLatencyReporter: RecordingLatencyReporting {
    private let logWriter: any RecordingLatencyLogWriting

    init(logWriter: any RecordingLatencyLogWriting = OSLogRecordingLatencyWriter()) {
        self.logWriter = logWriter
    }

    func report(_ report: RecordingLatencyTrace.Report) {
        logWriter.log(summary: report.summary, privacy: .private)
    }
}
