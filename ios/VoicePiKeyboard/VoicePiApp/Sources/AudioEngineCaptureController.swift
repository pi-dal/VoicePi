import AVFAudio
import Foundation
import os
import OSLog
import VoicePiCore

// MARK: - Audio Capture Events

/// System audio session lifecycle events forwarded from AVAudioSession notifications.
public enum WarmAudioSessionEvent: Equatable, Sendable {
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case routeChanged(reasonRawValue: UInt)
}

/// Callback signatures delivered from the audio backend to `WarmAudioSessionManager`.
public struct WarmAudioCaptureCallbacks: Sendable {
    public let onPCMChunk: @Sendable (Data) -> Void
    public let onAudioLevels: @Sendable ([Float]) -> Void
    public let onSessionEvent: @Sendable (WarmAudioSessionEvent) -> Void

    public init(
        onPCMChunk: @escaping @Sendable (Data) -> Void,
        onAudioLevels: @escaping @Sendable ([Float]) -> Void,
        onSessionEvent: @escaping @Sendable (WarmAudioSessionEvent) -> Void
    ) {
        self.onPCMChunk = onPCMChunk
        self.onAudioLevels = onAudioLevels
        self.onSessionEvent = onSessionEvent
    }
}

// MARK: - Capture Backend Protocol

/// Abstraction over live `AVAudioSession` + `AVAudioEngine` warm capture so unit tests
/// and iOS Simulator runs can execute cleanly without physical microphone hardware.
public protocol WarmAudioCaptureControlling: AnyObject, Sendable {
    /// Whether the backend is currently running in simulated (no-hardware) mode.
    var isSimulated: Bool { get }

    /// Configures and activates the background warm audio session in input-muted standby.
    /// Does NOT play silent audio; keeps `AVAudioEngine` running with software frame gating.
    func startWarmStandby(
        allowBluetoothHFP: Bool,
        callbacks: WarmAudioCaptureCallbacks
    ) throws

    /// Opens or closes the capture gate (`AVAudioApplication.shared.setInputMuted(!open)`).
    /// When closing the gate, synchronously flushes any pending tail PCM chunk before muting.
    func setRecordingGate(open: Bool)

    /// Re-arms standby after an audio interruption ends with `.shouldResume` without
    /// deactivating `AVAudioSession` with `.notifyOthersOnDeactivation` or clearing `callbacks`.
    func resumeWarmStandby(allowBluetoothHFP: Bool) throws

    /// Reconfigures `AVAudioSession` (e.g. toggling `allowBluetoothHFP`) and rebuilds the tap
    /// and `AVAudioConverter` from the fresh hardware input format while preserving `isGateOpen`.
    func reconfigureSession(allowBluetoothHFP: Bool) throws

    /// Stops the engine, removes taps/observers, and deactivates `AVAudioSession`
    /// with `.notifyOthersOnDeactivation`.
    func deactivate()
}

// MARK: - Capture Error

public enum WarmAudioCaptureError: LocalizedError, Sendable {
    case unsupportedInputFormat
    case converterUnavailable
    case engineStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedInputFormat:
            return "Microphone input format is unavailable on this device."
        case .converterUnavailable:
            return "Unable to create 16 kHz mono audio converter."
        case .engineStartFailed(let detail):
            return "Failed to start audio capture engine: \(detail)"
        }
    }
}

// MARK: - Live AVAudioEngine Controller

/// Production iOS audio backend implementing Spec Section 4.2:
/// - Default `AVAudioSession` options `[.mixWithOthers, .defaultToSpeaker]` (protects AirPods A2DP).
/// - Conditionally appends `.allowBluetoothHFP` ONLY when `allowBluetoothHFP == true`.
/// - Zero silent audio-player hack: maintains `.playAndRecord` with `setInputMuted(true)`
///   plus a lock-free software gate discarding frames while in `.standby`.
/// - Serialized rebuild on `AVAudioEngineConfigurationChange`, relevant route changes, and live
///   `allowBluetoothHFP` updates so hardware sample-rate / channel changes never kill capture.
public final class LiveAudioEngineCaptureController: WarmAudioCaptureControlling, @unchecked Sendable {
    /// 100 ms of 16 kHz mono Float32 PCM (1,600 samples * 4 bytes = 6,400 bytes -> 3,200 bytes Int16).
    public static let float32ChunkByteSize = 6_400
    public static let targetSampleRate: Double = 16_000

    private static let logger = Logger(subsystem: "com.pidal.voicepi", category: "AudioCapture")

    private final class ObserverTokenBox: @unchecked Sendable {
        let token: NSObjectProtocol
        init(_ token: NSObjectProtocol) { self.token = token }
    }

    private struct MutableState: @unchecked Sendable {
        var engine: AVAudioEngine?
        var callbacks: WarmAudioCaptureCallbacks?
        var allowBluetoothHFP = false
        var isRunning = false
        var isRebuildingEngine = false
        var isGateOpen = false
        var isSimulatedFallback = false
        var pendingPCM = Data()
        var smoothedLevels: [Float] = VoicePiSessionSnapshot.defaultLevels
        var simulatedTask: Task<Void, Never>?
        var interruptionObserver: ObserverTokenBox?
        var routeObserver: ObserverTokenBox?
        var engineConfigObserver: ObserverTokenBox?
    }

    private let state = OSAllocatedUnfairLock(initialState: MutableState())
    private let rebuildQueue = DispatchQueue(
        label: "com.pidal.voicepi.audio-engine-rebuild",
        qos: .userInitiated
    )

    public init() {}

    deinit {
        deactivate()
    }

    public var isSimulated: Bool {
        state.withLock { $0.isSimulatedFallback }
    }

    public func startWarmStandby(
        allowBluetoothHFP: Bool,
        callbacks: WarmAudioCaptureCallbacks
    ) throws {
        deactivate()

        state.withLock { current in
            current.callbacks = callbacks
            current.allowBluetoothHFP = allowBluetoothHFP
            current.isGateOpen = false
            current.pendingPCM.removeAll(keepingCapacity: true)
            current.smoothedLevels = VoicePiSessionSnapshot.defaultLevels
        }

        installSessionNotificationObservers()

        state.withLock { $0.isRebuildingEngine = true }
        defer { state.withLock { $0.isRebuildingEngine = false } }

        do {
            try configureAudioSession(allowBluetoothHFP: allowBluetoothHFP)
            try startAudioEngineAndObserveConfig()
            try? AVAudioApplication.shared.setInputMuted(true)
            state.withLock { current in
                current.isRunning = true
                current.isSimulatedFallback = false
            }
        } catch {
            #if targetEnvironment(simulator)
            Self.logger.notice("Simulator audio hardware unavailable (\(error.localizedDescription, privacy: .public)); entering simulated standby fallback.")
            startSimulatedFallback()
            #else
            removeAllNotificationObservers()
            throw error
            #endif
        }
    }

    public func resumeWarmStandby(allowBluetoothHFP: Bool) throws {
        try rebuildQueue.sync {
            let snapshot = state.withLock { ($0.callbacks, $0.isSimulatedFallback) }
            guard snapshot.0 != nil else { return }

            state.withLock { current in
                current.allowBluetoothHFP = allowBluetoothHFP
                current.isGateOpen = false
                current.pendingPCM.removeAll(keepingCapacity: true)
                current.smoothedLevels = VoicePiSessionSnapshot.defaultLevels
            }

            if snapshot.1 {
                return
            }

            // Tear down ONLY engine/tap; do NOT deactivate AVAudioSession or clear callbacks.
            state.withLock { $0.isRebuildingEngine = true }
            defer { state.withLock { $0.isRebuildingEngine = false } }

            tearDownEngineOnly()
            try configureAudioSession(allowBluetoothHFP: allowBluetoothHFP)
            try startAudioEngineAndObserveConfig()
            try? AVAudioApplication.shared.setInputMuted(true)
            state.withLock { $0.isRunning = true }
        }
    }

    public func reconfigureSession(allowBluetoothHFP: Bool) throws {
        try rebuildQueue.sync {
            let snapshot = state.withLock { ($0.isRunning, $0.isGateOpen, $0.isSimulatedFallback) }
            state.withLock { $0.allowBluetoothHFP = allowBluetoothHFP }
            guard snapshot.0, !snapshot.2 else { return }

            state.withLock { $0.isRebuildingEngine = true }
            defer { state.withLock { $0.isRebuildingEngine = false } }

            tearDownEngineOnly()
            try configureAudioSession(allowBluetoothHFP: allowBluetoothHFP)
            try startAudioEngineAndObserveConfig()
            try? AVAudioApplication.shared.setInputMuted(!snapshot.1)
        }
    }

    public func setRecordingGate(open: Bool) {
        let (wasSimulated, flushedChunks, callbacks): (Bool, [Data], WarmAudioCaptureCallbacks?) = state.withLock { current in
            current.isGateOpen = open
            if open {
                current.pendingPCM.removeAll(keepingCapacity: true)
                return (current.isSimulatedFallback, [], current.callbacks)
            } else {
                let tail = RealtimePCMChunker.appendAndChunk(
                    pending: &current.pendingPCM,
                    incoming: Data(),
                    chunkSize: Self.float32ChunkByteSize,
                    flushTail: true
                )
                current.smoothedLevels = VoicePiSessionSnapshot.defaultLevels
                return (current.isSimulatedFallback, tail, current.callbacks)
            }
        }

        if !wasSimulated {
            try? AVAudioApplication.shared.setInputMuted(!open)
        }

        if !open {
            for chunk in flushedChunks {
                callbacks?.onPCMChunk(chunk)
            }
            callbacks?.onAudioLevels(VoicePiSessionSnapshot.defaultLevels)
        }
    }

    public func deactivate() {
        let (simulatedTaskToCancel, wasSimulated) = state.withLock { current -> (Task<Void, Never>?, Bool) in
            let simTask = current.simulatedTask
            let simulated = current.isSimulatedFallback
            current.simulatedTask = nil
            current.callbacks = nil
            current.isRunning = false
            current.isGateOpen = false
            current.isSimulatedFallback = false
            current.pendingPCM.removeAll(keepingCapacity: false)
            current.smoothedLevels = VoicePiSessionSnapshot.defaultLevels
            return (simTask, simulated)
        }

        removeAllNotificationObservers()
        simulatedTaskToCancel?.cancel()
        tearDownEngineOnly()

        if !wasSimulated {
            try? AVAudioApplication.shared.setInputMuted(false)
            try? AVAudioSession.sharedInstance().setActive(
                false,
                options: [.notifyOthersOnDeactivation]
            )
        }
    }

    // MARK: - AVAudioSession & Engine Setup

    private func configureAudioSession(allowBluetoothHFP: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [
            .mixWithOthers,
            .defaultToSpeaker,
        ]
        // Spec 4.2: ONLY opt into HFP when explicitly enabled so AirPods retain A2DP stereo.
        if allowBluetoothHFP {
            options.insert(.allowBluetoothHFP)
        }

        try session.setCategory(.playAndRecord, mode: .measurement, options: options)
        try? session.setPreferredSampleRate(Self.targetSampleRate)
        try? session.setPreferredIOBufferDuration(0.02)
        try session.setActive(true)
    }

    private func startAudioEngineAndObserveConfig() throws {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw WarmAudioCaptureError.unsupportedInputFormat
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw WarmAudioCaptureError.converterUnavailable
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw WarmAudioCaptureError.converterUnavailable
        }

        let bufferSize = AVAudioFrameCount(max(512, Int(inputFormat.sampleRate * 0.04)))
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: inputFormat) { [weak self] buffer, _ in
            self?.processIncomingAudio(buffer: buffer, converter: converter, targetFormat: targetFormat)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw WarmAudioCaptureError.engineStartFailed(error.localizedDescription)
        }

        let configObs = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            guard let self, !self.state.withLock({ $0.isRebuildingEngine }) else { return }
            self.scheduleSerializedEngineRebuild(reason: "AVAudioEngineConfigurationChange")
        }
        let configBox = ObserverTokenBox(configObs)

        let previousConfigObserver = state.withLockUnchecked { current -> ObserverTokenBox? in
            let prev = current.engineConfigObserver
            current.engine = engine
            current.engineConfigObserver = configBox
            return prev
        }
        if let previousConfigObserver {
            NotificationCenter.default.removeObserver(previousConfigObserver.token)
        }
    }

    private func tearDownEngineOnly() {
        let (engineToStop, configObs) = state.withLockUnchecked { current -> (AVAudioEngine?, ObserverTokenBox?) in
            let pair = (current.engine, current.engineConfigObserver)
            current.engine = nil
            current.engineConfigObserver = nil
            return pair
        }

        if let configObs {
            NotificationCenter.default.removeObserver(configObs.token)
        }
        if let engineToStop {
            engineToStop.inputNode.removeTap(onBus: 0)
            engineToStop.stop()
            engineToStop.reset()
        }
    }

    private func scheduleSerializedEngineRebuild(reason: String) {
        rebuildQueue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.state.withLock {
                ($0.isRunning, $0.isGateOpen, $0.isSimulatedFallback, $0.allowBluetoothHFP)
            }
            guard snapshot.0, !snapshot.2 else { return }

            self.state.withLock { $0.isRebuildingEngine = true }
            defer { self.state.withLock { $0.isRebuildingEngine = false } }

            self.tearDownEngineOnly()
            do {
                try self.configureAudioSession(allowBluetoothHFP: snapshot.3)
                try self.startAudioEngineAndObserveConfig()
                try? AVAudioApplication.shared.setInputMuted(!snapshot.1)
                Self.logger.notice("Rebuilt AVAudioEngine cleanly after \(reason, privacy: .public) (gateOpen=\(snapshot.1)).")
            } catch {
                Self.logger.error("Failed to rebuild AVAudioEngine after \(reason, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func shouldRebuildEngine(forRouteReasonRawValue rawReason: UInt) -> Bool {
        guard let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else {
            return false
        }
        switch reason {
        case .newDeviceAvailable,
             .oldDeviceUnavailable,
             .categoryChange,
             .override,
             .wakeFromSleep,
             .noSuitableRouteForCategory,
             .routeConfigurationChange:
            return true
        default:
            return false
        }
    }

    // MARK: - Audio Buffer Conversion & RMS Metering

    private func processIncomingAudio(
        buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) {
        let gateOpen = state.withLock { $0.isGateOpen }
        guard gateOpen, buffer.frameLength > 0 else { return }

        guard let convertedData = Self.convertToTargetFloat32PCM(
            buffer: buffer,
            converter: converter,
            targetFormat: targetFormat
        ), !convertedData.isEmpty else {
            return
        }

        let rawLevels = Self.computeFiveBarLevels(fromFloat32PCM: convertedData)

        let (chunks, smoothed, callbacks): ([Data], [Float], WarmAudioCaptureCallbacks?) = state.withLock { current in
            guard current.isGateOpen else {
                return ([], VoicePiSessionSnapshot.defaultLevels, nil)
            }
            let produced = RealtimePCMChunker.appendAndChunk(
                pending: &current.pendingPCM,
                incoming: convertedData,
                chunkSize: Self.float32ChunkByteSize,
                flushTail: false
            )
            for idx in 0..<VoicePiSessionSnapshot.defaultBarCount {
                let prev = current.smoothedLevels[idx]
                let next = rawLevels[idx]
                current.smoothedLevels[idx] = prev * 0.35 + next * 0.65
            }
            return (produced, current.smoothedLevels, current.callbacks)
        }

        guard let callbacks else { return }
        for chunk in chunks {
            callbacks.onPCMChunk(chunk)
        }
        callbacks.onAudioLevels(smoothed)
    }

    private static func convertToTargetFloat32PCM(
        buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) -> Data? {
        let ratio = targetFormat.sampleRate / max(buffer.format.sampleRate, 1)
        let capacity = AVAudioFrameCount(max(64, Int(ceil(Double(buffer.frameLength) * ratio)) + 32))
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            return nil
        }

        final class InputBox: @unchecked Sendable {
            var consumed = false
            let buffer: AVAudioPCMBuffer
            init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        }
        let box = InputBox(buffer)

        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if box.consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            box.consumed = true
            outStatus.pointee = .haveData
            return box.buffer
        }

        guard status != .error, conversionError == nil, outputBuffer.frameLength > 0,
              let channelData = outputBuffer.floatChannelData?[0] else {
            return nil
        }

        let byteCount = Int(outputBuffer.frameLength) * MemoryLayout<Float>.size
        return Data(bytes: channelData, count: byteCount)
    }

    /// Computes 5 normalized perceptual acoustic bars (`0...1`) from mono Float32 PCM samples.
    public static func computeFiveBarLevels(fromFloat32PCM data: Data) -> [Float] {
        let sampleCount = data.count / MemoryLayout<Float>.size
        guard sampleCount > 0 else { return VoicePiSessionSnapshot.defaultLevels }

        let barCount = VoicePiSessionSnapshot.defaultBarCount
        let weights: [Float] = [0.76, 0.94, 1.0, 0.92, 0.74]
        var levels = [Float](repeating: 0.08, count: barCount)

        data.withUnsafeBytes { rawBuffer in
            let floats = rawBuffer.bindMemory(to: Float.self)
            let segmentLength = max(1, sampleCount / barCount)
            for bar in 0..<barCount {
                let start = min(bar * segmentLength, sampleCount - 1)
                let end = (bar == barCount - 1) ? sampleCount : min(start + segmentLength, sampleCount)
                var sumSquares: Float = 0
                var count = 0
                for idx in start..<end {
                    let s = floats[idx]
                    sumSquares += s * s
                    count += 1
                }
                let rms = count > 0 ? sqrt(sumSquares / Float(count)) : 0
                let db = 20 * log10(max(rms, 1e-5))
                let normalized = min(max((db + 52) / 44, 0.08), 1.0)
                levels[bar] = min(max(normalized * weights[bar], 0.08), 1.0)
            }
        }
        return levels
    }

    // MARK: - Simulator Fallback & Notification Observers

    private func startSimulatedFallback() {
        let task = Task { [weak self] in
            var phase: Double = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(90))
                guard let self else { return }
                let (gateOpen, callbacks) = self.state.withLock { ($0.isGateOpen, $0.callbacks) }
                guard gateOpen else { continue }
                phase += 0.55
                let levels: [Float] = (0..<5).map { idx in
                    Float(0.20 + abs(sin(phase + Double(idx) * 0.72)) * 0.72)
                }
                callbacks?.onAudioLevels(levels)
            }
        }

        state.withLock { current in
            current.isRunning = true
            current.isSimulatedFallback = true
            current.simulatedTask = task
        }
    }

    private func installSessionNotificationObservers() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        let interruptionObs = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: nil
        ) { [weak self] notification in
            guard let self,
                  let info = notification.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                return
            }
            let callbacks = self.state.withLock { $0.callbacks }
            switch type {
            case .began:
                self.setRecordingGate(open: false)
                callbacks?.onSessionEvent(.interruptionBegan)
            case .ended:
                let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                callbacks?.onSessionEvent(.interruptionEnded(shouldResume: options.contains(.shouldResume)))
            @unknown default:
                break
            }
        }

        let routeObs = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: nil
        ) { [weak self] notification in
            guard let self,
                  let info = notification.userInfo,
                  let rawReason = info[AVAudioSessionRouteChangeReasonKey] as? UInt else {
                return
            }
            if Self.shouldRebuildEngine(forRouteReasonRawValue: rawReason),
               !self.state.withLock({ $0.isRebuildingEngine }) {
                self.scheduleSerializedEngineRebuild(reason: "routeChange(\(rawReason))")
            }
            let callbacks = self.state.withLock { $0.callbacks }
            callbacks?.onSessionEvent(.routeChanged(reasonRawValue: rawReason))
        }

        let interruptionBox = ObserverTokenBox(interruptionObs)
        let routeBox = ObserverTokenBox(routeObs)
        state.withLock { current in
            current.interruptionObserver = interruptionBox
            current.routeObserver = routeBox
        }
    }

    private func removeAllNotificationObservers() {
        let (interruptionBox, routeBox, configBox) = state.withLock {
            current -> (ObserverTokenBox?, ObserverTokenBox?, ObserverTokenBox?) in
            let tuple = (current.interruptionObserver, current.routeObserver, current.engineConfigObserver)
            current.interruptionObserver = nil
            current.routeObserver = nil
            current.engineConfigObserver = nil
            return tuple
        }

        let center = NotificationCenter.default
        if let interruptionBox { center.removeObserver(interruptionBox.token) }
        if let routeBox { center.removeObserver(routeBox.token) }
        if let configBox { center.removeObserver(configBox.token) }
    }
}
