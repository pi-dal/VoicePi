import AppKit
import AVFoundation
import os
import Speech

@MainActor
protocol SpeechRecorderDelegate: AnyObject {
    func speechRecorderDidStart(_ recorder: SpeechRecorder)
    func speechRecorder(_ recorder: SpeechRecorder, didUpdateTranscript transcript: String, isFinal: Bool)
    func speechRecorder(_ recorder: SpeechRecorder, didUpdateMetering normalizedLevel: CGFloat)
    func speechRecorder(_ recorder: SpeechRecorder, didFail error: Error)
    func speechRecorderDidStop(_ recorder: SpeechRecorder, finalTranscript: String, audioFileURL: URL?)
}

enum SpeechRecorderMode: Equatable {
    case appleSpeechStreaming
    case captureOnly
}

enum SpeechRecorderError: LocalizedError {
    case recognizerUnavailable
    case speechAuthorizationDenied
    case microphoneAuthorizationDenied
    case engineStartFailed(String)
    case alreadyRecording
    case audioFileCreationFailed(String)

    var errorDescription: String? {
        switch self {
        case .recognizerUnavailable:
            return "Speech recognizer is unavailable for the selected language."
        case .speechAuthorizationDenied:
            return "Speech recognition permission was not granted."
        case .microphoneAuthorizationDenied:
            return "Microphone permission was not granted."
        case .engineStartFailed(let reason):
            return "Failed to start audio engine: \(reason)"
        case .alreadyRecording:
            return "Speech recording is already in progress."
        case .audioFileCreationFailed(let reason):
            return "Failed to create the recording file: \(reason)"
        }
    }
}

private final class RealtimeFallbackPCMBuffer: @unchecked Sendable {
    private let maxBytes: Int
    private let lock = OSAllocatedUnfairLock<Data>(initialState: Data())

    init(maxBytes: Int = 10 * 1024 * 1024) {
        self.maxBytes = maxBytes
    }

    func append(_ frame: Data) {
        guard !frame.isEmpty else { return }
        lock.withLock { buffer in
            guard buffer.count + frame.count <= maxBytes else { return }
            if buffer.isEmpty {
                buffer.reserveCapacity(128 * 1024)
            }
            buffer.append(frame)
        }
    }

    func snapshotData() -> Data {
        lock.withLock { $0 }
    }

    func reset() {
        lock.withLock { $0.removeAll(keepingCapacity: false) }
    }
}

/// Immutable per-session capture context owned by the audio tap closure so the
/// real-time CoreAudio callback never reads `@MainActor` mutable state or blocks on disk I/O.
private final class AudioTapSessionContext: @unchecked Sendable {
    let recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    let audioFile: AVAudioFile?
    let fileWriteQueue: DispatchQueue?
    let capturedAudioFrameHandler: ((Data) -> Void)?
    let fallbackPCMBuffer: RealtimeFallbackPCMBuffer?
    let captureFrameConverter: AVAudioConverter?
    let captureOutputPCMFormat: AVAudioFormat?
    let scratchOutputBuffer: AVAudioPCMBuffer?
    let meterMinInterval: TimeInterval = 1.0 / 30.0

    private let lock = NSLock()
    private var active = true
    private var lastMeterUptime: TimeInterval = 0

    init(
        recognitionRequest: SFSpeechAudioBufferRecognitionRequest?,
        audioFile: AVAudioFile?,
        fileWriteQueue: DispatchQueue?,
        capturedAudioFrameHandler: ((Data) -> Void)?,
        fallbackPCMBuffer: RealtimeFallbackPCMBuffer?,
        captureFrameConverter: AVAudioConverter?,
        captureOutputPCMFormat: AVAudioFormat?,
        scratchOutputBuffer: AVAudioPCMBuffer?
    ) {
        self.recognitionRequest = recognitionRequest
        self.audioFile = audioFile
        self.fileWriteQueue = fileWriteQueue
        self.capturedAudioFrameHandler = capturedAudioFrameHandler
        self.fallbackPCMBuffer = fallbackPCMBuffer
        self.captureFrameConverter = captureFrameConverter
        self.captureOutputPCMFormat = captureOutputPCMFormat
        self.scratchOutputBuffer = scratchOutputBuffer
    }

    var isActive: Bool {
        lock.withLock { active }
    }

    func deactivate() {
        lock.withLock { active = false }
    }

    func shouldPublishMeter(now: TimeInterval) -> Bool {
        lock.withLock {
            guard active else { return false }
            if now - lastMeterUptime >= meterMinInterval {
                lastMeterUptime = now
                return true
            }
            return false
        }
    }
}

@MainActor
final class SpeechRecorder: NSObject {
    weak var delegate: SpeechRecorderDelegate?

    private var audioEngine = AVAudioEngine()
    private let stopPolicy: SpeechRecorderStopPolicy
    private let fileWriteQueue = DispatchQueue(label: "VoicePi.SpeechRecorder.FileWrite", qos: .utility)

    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    private(set) var localeIdentifier: String
    private(set) var isRecording = false
    private(set) var latestTranscript = ""
    private(set) var currentMode: SpeechRecorderMode = .appleSpeechStreaming
    private(set) var latestAudioFileURL: URL?

    private var audioTapInstalled = false
    private var needsEngineReset = false
    private var engineConfigObserver: NSObjectProtocol?
    private var activeTapContext: AudioTapSessionContext?
    private var managedTempAudioFileURL: URL?
    private var meterEnvelope: CGFloat = 0
    private var didResolveStop = false
    private var stopContinuation: CheckedContinuation<String, Never>?
    private var stopFallbackTask: Task<Void, Never>?

    private struct CachedConverterKey: Equatable {
        let sampleRate: Double
        let channelCount: AVAudioChannelCount
        let commonFormatRaw: UInt
        let isInterleaved: Bool
    }

    private var activeAudioFile: AVAudioFile?
    private var activeFallbackPCMBuffer: RealtimeFallbackPCMBuffer?
    private var captureFormat: AVAudioFormat?
    private var capturedAudioFrameHandler: ((Data) -> Void)?
    private var cachedConverterKey: CachedConverterKey?
    private var cachedConverter: AVAudioConverter?
    private var cachedScratchBuffer: AVAudioPCMBuffer?
    private var captureFrameConverter: AVAudioConverter?
    private var captureOutputPCMFormat: AVAudioFormat?

    init(
        localeIdentifier: String = "zh-CN",
        stopPolicy: SpeechRecorderStopPolicy = .default
    ) {
        self.localeIdentifier = localeIdentifier
        self.stopPolicy = stopPolicy
        super.init()
        observeAudioEngineConfigurationChanges()
    }

    private func observeAudioEngineConfigurationChanges() {
        if let engineConfigObserver {
            NotificationCenter.default.removeObserver(engineConfigObserver)
        }
        engineConfigObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.needsEngineReset = true
                self.cachedConverterKey = nil
                self.cachedConverter = nil
                self.cachedScratchBuffer = nil
            }
        }
    }

    private func recreateAudioEngine() {
        removeTapIfNeeded()
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine = AVAudioEngine()
        needsEngineReset = false
        cachedConverterKey = nil
        cachedConverter = nil
        cachedScratchBuffer = nil
        observeAudioEngineConfigurationChanges()
    }

    deinit {
        if let engineConfigObserver {
            NotificationCenter.default.removeObserver(engineConfigObserver)
        }
    }

    func updateLocale(identifier: String) {
        guard identifier != localeIdentifier else { return }
        localeIdentifier = identifier
        if speechRecognizer != nil {
            let recognizer = SFSpeechRecognizer(locale: Locale(identifier: identifier))
            recognizer?.defaultTaskHint = .dictation
            speechRecognizer = recognizer
        }
    }

    func requestAuthorizations(requiresSpeechRecognition: Bool) async throws {
        if requiresSpeechRecognition {
            guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
                throw SpeechRecorderError.speechAuthorizationDenied
            }
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined, .denied, .restricted:
            throw SpeechRecorderError.microphoneAuthorizationDenied
        @unknown default:
            throw SpeechRecorderError.microphoneAuthorizationDenied
        }
    }

    func startRecording(
        mode: SpeechRecorderMode = .appleSpeechStreaming,
        outputAudioFileURL: URL? = nil,
        preferredMicrophoneUID: String? = nil,
        onCapturedAudioFrame: ((Data) -> Void)? = nil
    ) async throws {
        guard !isRecording else {
            throw SpeechRecorderError.alreadyRecording
        }

        let needsSpeechRecognition = mode == .appleSpeechStreaming
        try await requestAuthorizations(requiresSpeechRecognition: needsSpeechRecognition)

        if mode == .appleSpeechStreaming {
            let recognizer = speechRecognizer ?? SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
            guard let recognizer, recognizer.isAvailable else {
                throw SpeechRecorderError.recognizerUnavailable
            }
            speechRecognizer = recognizer
            recognizer.defaultTaskHint = .dictation
        }

        resetForNewRecording()
        currentMode = mode

        if needsEngineReset {
            audioEngine.reset()
            needsEngineReset = false
        }

        let trimmedMicUID = preferredMicrophoneUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedMicUID.isEmpty,
           let matchedDevice = AudioInputDevices.device(uid: trimmedMicUID) {
            if !AudioInputDevices.applyInputDevice(matchedDevice.id, to: audioEngine) {
                // Failed device binding can leave an AVAudioEngine silent; recreate to use system default cleanly.
                recreateAudioEngine()
            }
        } else if !trimmedMicUID.isEmpty {
            // Saved device unplugged — ensure engine uses current system default input cleanly.
            recreateAudioEngine()
        }

        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        capturedAudioFrameHandler = mode == .captureOnly ? onCapturedAudioFrame : nil

        var scratchPCMBuffer: AVAudioPCMBuffer?
        if capturedAudioFrameHandler != nil {
            let outputFormat = SpeechRecorderMath.realtimePCMFormat
            let key = CachedConverterKey(
                sampleRate: inputFormat.sampleRate,
                channelCount: inputFormat.channelCount,
                commonFormatRaw: inputFormat.commonFormat.rawValue,
                isInterleaved: inputFormat.isInterleaved
            )
            let canDirectCopy =
                inputFormat.sampleRate == outputFormat.sampleRate &&
                inputFormat.channelCount == outputFormat.channelCount &&
                inputFormat.commonFormat == .pcmFormatInt16

            let converter: AVAudioConverter?
            if cachedConverterKey == key, let cached = cachedConverter {
                cached.reset()
                converter = cached
                scratchPCMBuffer = cachedScratchBuffer
            } else {
                converter = AVAudioConverter(from: inputFormat, to: outputFormat)
                let ratio = outputFormat.sampleRate / max(inputFormat.sampleRate, 1)
                let scratchCapacity = AVAudioFrameCount(max(1024, Int(ceil(4096.0 * ratio))))
                scratchPCMBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: scratchCapacity)
                cachedConverterKey = key
                cachedConverter = converter
                cachedScratchBuffer = scratchPCMBuffer
            }

            if converter == nil, !canDirectCopy {
                throw SpeechRecorderError.engineStartFailed("Failed to initialize realtime audio converter.")
            }

            captureFrameConverter = converter
            captureOutputPCMFormat = outputFormat
        }

        // For realtime streaming without an explicit output URL, retain converted 16kHz Int16 PCM in
        // memory (32 KB/s) instead of writing uncompressed 48kHz Float32 .caf (384 KB/s) to disk,
        // materializing a compact .wav file lazily only if batch fallback actually triggers.
        let useInMemoryRealtimeFallback = (mode == .captureOnly) && (capturedAudioFrameHandler != nil) && (outputAudioFileURL == nil)
        let shouldWriteAudioFile = (!useInMemoryRealtimeFallback) && ((mode == .captureOnly) || (outputAudioFileURL != nil))
        if useInMemoryRealtimeFallback {
            activeFallbackPCMBuffer = RealtimeFallbackPCMBuffer()
        } else if shouldWriteAudioFile {
            let audioFileURL = outputAudioFileURL ?? makeTemporaryRecordingURL()
            do {
                activeAudioFile = try AVAudioFile(
                    forWriting: audioFileURL,
                    settings: inputFormat.settings,
                    commonFormat: inputFormat.commonFormat,
                    interleaved: inputFormat.isInterleaved
                )
                latestAudioFileURL = audioFileURL
                if outputAudioFileURL == nil {
                    managedTempAudioFileURL = audioFileURL
                }
                captureFormat = inputFormat
            } catch {
                throw SpeechRecorderError.audioFileCreationFailed(error.localizedDescription)
            }
        }

        if mode == .appleSpeechStreaming {
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = false
            if #available(macOS 13.0, *) {
                request.addsPunctuation = false
            }
            recognitionRequest = request

            recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
                guard let self else { return }

                Task { @MainActor [weak self] in
                    guard let self else { return }

                    if let result {
                        let transcript = result.bestTranscription.formattedString
                            .trimmingCharacters(in: .whitespacesAndNewlines)

                        if !transcript.isEmpty {
                            self.latestTranscript = transcript
                        }

                        self.delegate?.speechRecorder(
                            self,
                            didUpdateTranscript: self.latestTranscript,
                            isFinal: result.isFinal
                        )

                        if result.isFinal {
                            self.finishStopIfNeeded(with: self.latestTranscript)
                        }
                    }

                    if let error {
                        self.delegate?.speechRecorder(self, didFail: error)

                        if self.didResolveStop {
                            self.cleanupAfterStop()
                        } else {
                            self.finishStopIfNeeded(with: self.latestTranscript)
                        }
                    }
                }
            }
        }

        let tapContext = AudioTapSessionContext(
            recognitionRequest: recognitionRequest,
            audioFile: activeAudioFile,
            fileWriteQueue: activeAudioFile != nil ? fileWriteQueue : nil,
            capturedAudioFrameHandler: capturedAudioFrameHandler,
            fallbackPCMBuffer: activeFallbackPCMBuffer,
            captureFrameConverter: captureFrameConverter,
            captureOutputPCMFormat: captureOutputPCMFormat,
            scratchOutputBuffer: scratchPCMBuffer
        )
        activeTapContext = tapContext
        installTapIfNeeded(context: tapContext)

        do {
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            // Retry once after an explicit engine reset if hardware route changed silently.
            removeTapIfNeeded()
            audioEngine.reset()
            installTapIfNeeded(context: tapContext)
            do {
                audioEngine.prepare()
                try audioEngine.start()
            } catch {
                removeTapIfNeeded()
                tapContext.deactivate()
                activeTapContext = nil
                recognitionRequest?.endAudio()
                recognitionTask?.cancel()
                recognitionTask = nil
                recognitionRequest = nil
                activeAudioFile = nil
                captureFormat = nil
                throw SpeechRecorderError.engineStartFailed(error.localizedDescription)
            }
        }

        isRecording = true
        delegate?.speechRecorderDidStart(self)
    }

    func stopRecording() async -> String {
        guard isRecording || recognitionTask != nil || recognitionRequest != nil else {
            return latestTranscript
        }

        isRecording = false

        if audioEngine.isRunning {
            audioEngine.stop()
        }

        activeTapContext?.deactivate()
        removeTapIfNeeded()
        recognitionRequest?.endAudio()

        // Ensure all asynchronously queued audio buffers have flushed to disk before callers read latestAudioFileURL.
        if activeAudioFile != nil {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                fileWriteQueue.async {
                    continuation.resume()
                }
            }
        }

        if currentMode == .captureOnly {
            let captured = latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            finishStopIfNeeded(with: captured)
            return captured
        }

        let currentTranscript = latestTranscript

        return await withCheckedContinuation { continuation in
            stopContinuation = continuation

            stopFallbackTask?.cancel()
            let fallbackDelay = stopPolicy.fallbackDelay(forCurrentTranscript: currentTranscript)
            stopFallbackTask = Task { [weak self] in
                try? await Task.sleep(for: fallbackDelay)
                await MainActor.run {
                    guard let self else { return }
                    let fallback = self.latestTranscript.isEmpty ? currentTranscript : self.latestTranscript
                    self.finishStopIfNeeded(with: fallback)
                }
            }
        }
    }

    func cancelImmediately() {
        stopFallbackTask?.cancel()
        stopFallbackTask = nil

        if audioEngine.isRunning {
            audioEngine.stop()
        }

        activeTapContext?.deactivate()
        activeTapContext = nil
        removeTapIfNeeded()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        activeAudioFile = nil
        activeFallbackPCMBuffer?.reset()
        activeFallbackPCMBuffer = nil
        captureFormat = nil
        capturedAudioFrameHandler = nil
        captureFrameConverter = nil
        captureOutputPCMFormat = nil
        isRecording = false
        cleanupManagedTempAudioFile()

        let continuation = stopContinuation
        stopContinuation = nil
        continuation?.resume(returning: latestTranscript)
    }

    private func cleanupManagedTempAudioFile() {
        guard let tempURL = managedTempAudioFileURL else { return }
        managedTempAudioFileURL = nil
        fileWriteQueue.async {
            try? FileManager.default.removeItem(at: tempURL)
        }
    }

    private func resetForNewRecording() {
        stopFallbackTask?.cancel()
        stopFallbackTask = nil
        stopContinuation = nil
        didResolveStop = false
        latestTranscript = ""
        meterEnvelope = 0
        latestAudioFileURL = nil
        activeAudioFile = nil
        activeFallbackPCMBuffer?.reset()
        activeFallbackPCMBuffer = nil
        captureFormat = nil
        capturedAudioFrameHandler = nil
        captureFrameConverter = nil
        captureOutputPCMFormat = nil
        currentMode = .appleSpeechStreaming
        cleanupManagedTempAudioFile()

        if audioEngine.isRunning {
            audioEngine.stop()
        }

        activeTapContext?.deactivate()
        activeTapContext = nil
        removeTapIfNeeded()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
    }

    private func finishStopIfNeeded(with transcript: String) {
        guard !didResolveStop else { return }
        didResolveStop = true

        let finalTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)

        stopFallbackTask?.cancel()
        stopFallbackTask = nil

        let continuation = stopContinuation
        stopContinuation = nil

        let audioURL = latestAudioFileURL
        cleanupAfterStop()

        continuation?.resume(returning: finalTranscript)
        delegate?.speechRecorderDidStop(self, finalTranscript: finalTranscript, audioFileURL: audioURL)
    }

    private func cleanupAfterStop() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }

        activeTapContext?.deactivate()
        activeTapContext = nil
        removeTapIfNeeded()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        activeAudioFile = nil
        captureFormat = nil
        capturedAudioFrameHandler = nil
        captureFrameConverter = nil
        captureOutputPCMFormat = nil
        meterEnvelope = 0
    }

    private func installTapIfNeeded(context: AudioTapSessionContext) {
        guard !audioTapInstalled else { return }

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard context.isActive else { return }

            if let request = context.recognitionRequest {
                request.append(buffer)
            }

            if let audioFile = context.audioFile, let writeQueue = context.fileWriteQueue,
               let copiedBuffer = Self.copyPCMBuffer(buffer) {
                writeQueue.async {
                    do {
                        try audioFile.write(from: copiedBuffer)
                    } catch {
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.delegate?.speechRecorder(self, didFail: error)
                        }
                    }
                }
            }

            if
                let capturedAudioFrameHandler = context.capturedAudioFrameHandler,
                let outputFormat = context.captureOutputPCMFormat,
                let frameData = SpeechRecorderMath.convertToRealtimePCMData(
                    from: buffer,
                    converter: context.captureFrameConverter,
                    outputFormat: outputFormat,
                    reusableOutputBuffer: context.scratchOutputBuffer
                ),
                !frameData.isEmpty
            {
                capturedAudioFrameHandler(frameData)
                context.fallbackPCMBuffer?.append(frameData)
            }

            let now = ProcessInfo.processInfo.systemUptime
            if context.shouldPublishMeter(now: now) {
                let normalizedLevel = SpeechRecorderMath.normalizedLevel(from: buffer)
                Task { @MainActor [weak self] in
                    guard let self, self.isRecording else { return }
                    self.applyEnvelopeAndPublish(normalizedLevel)
                }
            }
        }

        audioTapInstalled = true
    }

    private nonisolated static func copyPCMBuffer(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else {
            return nil
        }
        copy.frameLength = source.frameLength
        let srcList = source.audioBufferList.pointee
        let dstList = copy.mutableAudioBufferList
        let bufferCount = Int(srcList.mNumberBuffers)
        let srcBuffers = UnsafeBufferPointer(
            start: UnsafeRawPointer(source.audioBufferList)
                .advanced(by: MemoryLayout<AudioBufferList>.offset(of: \.mBuffers)!)
                .assumingMemoryBound(to: AudioBuffer.self),
            count: bufferCount
        )
        let dstBuffers = UnsafeMutableBufferPointer(
            start: UnsafeMutableRawPointer(dstList)
                .advanced(by: MemoryLayout<AudioBufferList>.offset(of: \.mBuffers)!)
                .assumingMemoryBound(to: AudioBuffer.self),
            count: bufferCount
        )
        for i in 0..<bufferCount {
            if let srcData = srcBuffers[i].mData, let dstData = dstBuffers[i].mData {
                let bytes = Int(min(srcBuffers[i].mDataByteSize, dstBuffers[i].mDataByteSize))
                memcpy(dstData, srcData, bytes)
                dstBuffers[i].mDataByteSize = UInt32(bytes)
            }
        }
        return copy
    }

    private func removeTapIfNeeded() {
        guard audioTapInstalled else { return }
        audioEngine.inputNode.removeTap(onBus: 0)
        audioTapInstalled = false
    }

    /// Materializes a compact 16kHz Int16 mono WAV file from the in-memory realtime capture buffer
    /// on demand when realtime ASR degrades or falls back to batch transcription.
    func materializeFallbackWAVFileIfNeeded() -> URL? {
        if let existing = latestAudioFileURL {
            return existing
        }
        guard let pcmData = activeFallbackPCMBuffer?.snapshotData(), !pcmData.isEmpty else {
            return nil
        }

        let wavURL = makeTemporaryRecordingURL(fileExtension: "wav")
        let wavData = Self.makePCM16MonoWAVData(pcmData: pcmData, sampleRate: 16_000)
        do {
            try wavData.write(to: wavURL, options: .atomic)
            latestAudioFileURL = wavURL
            managedTempAudioFileURL = wavURL
            return wavURL
        } catch {
            return nil
        }
    }

    static func makePCM16MonoWAVData(pcmData: Data, sampleRate: UInt32) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(min(pcmData.count, Int(UInt32.max - 36)))
        let riffChunkSize = 36 &+ dataSize

        var wav = Data()
        wav.reserveCapacity(44 + Int(dataSize))
        wav.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        var riffLE = riffChunkSize.littleEndian
        withUnsafeBytes(of: &riffLE) { wav.append(contentsOf: $0) }
        wav.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        wav.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        var fmtSizeLE = UInt32(16).littleEndian
        withUnsafeBytes(of: &fmtSizeLE) { wav.append(contentsOf: $0) }
        var audioFormatLE = UInt16(1).littleEndian // PCM
        withUnsafeBytes(of: &audioFormatLE) { wav.append(contentsOf: $0) }
        var channelsLE = channels.littleEndian
        withUnsafeBytes(of: &channelsLE) { wav.append(contentsOf: $0) }
        var sampleRateLE = sampleRate.littleEndian
        withUnsafeBytes(of: &sampleRateLE) { wav.append(contentsOf: $0) }
        var byteRateLE = byteRate.littleEndian
        withUnsafeBytes(of: &byteRateLE) { wav.append(contentsOf: $0) }
        var blockAlignLE = blockAlign.littleEndian
        withUnsafeBytes(of: &blockAlignLE) { wav.append(contentsOf: $0) }
        var bitsLE = bitsPerSample.littleEndian
        withUnsafeBytes(of: &bitsLE) { wav.append(contentsOf: $0) }
        wav.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        var dataSizeLE = dataSize.littleEndian
        withUnsafeBytes(of: &dataSizeLE) { wav.append(contentsOf: $0) }
        wav.append(pcmData.prefix(Int(dataSize)))
        return wav
    }

    private func makeTemporaryRecordingURL(fileExtension: String = "caf") -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoicePiRecordings", isDirectory: true)

        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        return directory.appendingPathComponent("voicepi-\(UUID().uuidString).\(fileExtension)")
    }

    private func applyEnvelopeAndPublish(_ target: CGFloat) {
        meterEnvelope = SpeechRecorderMath.applyEnvelope(current: meterEnvelope, target: target)
        delegate?.speechRecorder(self, didUpdateMetering: meterEnvelope)
    }
}
