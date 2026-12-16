import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

// MARK: - ASR Streaming Delegate

public protocol ASRStreamDelegate: AnyObject, Sendable {
    func asrStream(_ stream: ASRStream, didReceivePartialText text: String)
    func asrStream(_ stream: ASRStream, didReceiveFinalText text: String)
    func asrStream(_ stream: ASRStream, didFailWithError error: Error)
}

// MARK: - ASR Stream

public final class ASRStream: @unchecked Sendable {
    public weak var delegate: ASRStreamDelegate?

    private let config: ASRConfig
    private let session: URLSession
    private var task: URLSessionDataTask?
    private var streamingTask: Task<Void, Never>?
    private var connectTask: Task<Bool, Never>?
    private var eventConsumerTask: Task<Void, Never>?
    private let lock = NSLock()

    // MARK: - Realtime Streaming Session

    /// WebSocket client for the active real-time session (Aliyun/Volcengine only).
    private var realtimeClient: RemoteASRStreamingClient?
    /// Float32 PCM buffer for OpenAI batch (accumulated during recording).
    private var accumulatedAudioData = Data()

    /// Serial PCM send queue: `sendAudioChunk` yields Int16 PCM data here;
    /// a single writer task consumes sequentially, guaranteeing ordering
    /// and preventing finishInput from racing against in-flight sends.
    private var pcmSendContinuation: AsyncStream<Data>.Continuation?
    /// The single writer task that drains `pcmSendStream` and sends via WebSocket.
    private var pcmSendTask: Task<Void, Never>?

    /// True once the WebSocket connection is established and the serial writer is active.
    /// Only read/written under `lock` to avoid Swift 6 data-race warnings.
    private var _realtimeConnected = false

    public init(config: ASRConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    // MARK: - Realtime Session Lifecycle

    private static let maxBatchAudioBytes = 10 * 1024 * 1024 // 10 MB cap (protects iOS Keyboard Extension 48 MB limit)

    /// Start a real-time streaming ASR session.
    /// For WebSocket providers (Aliyun/Volcengine): establishes a bounded serial PCM send queue,
    /// connects the WebSocket, and starts the writer task that drains the queue.
    /// For OpenAI-compatible: prepares an internal Float32 PCM buffer for batch processing
    /// at `finishRealtimeSession()`.
    public func startRealtimeSession() {
        cancel()

        // Bounded serial PCM send queue prevents unbounded memory growth in iOS Keyboard Extensions.
        let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(250))
        lock.withLock {
            accumulatedAudioData = Data()
            _realtimeConnected = false
            realtimeClient = nil
            pcmSendContinuation = continuation
            pcmSendTask = nil
        }

        let factorySession = session
        switch config.provider {
        case .openAICompatible:
            break
        case .aliyun:
            let client = AliyunRealtimeASRClient(transportFactory: { request in
                URLSessionWebSocketTransportFactory(session: factorySession).makeTransport(request: request)
            })
            startRealtimeWebSocketSession(client: client, pcmStream: stream)
        case .volcengine:
            let client = VolcengineRealtimeASRClient(transportFactory: { request in
                URLSessionWebSocketTransportFactory(session: factorySession).makeTransport(request: request)
            })
            startRealtimeWebSocketSession(client: client, pcmStream: stream)
        }
    }

    private func startRealtimeWebSocketSession(
        client: RemoteASRStreamingClient,
        pcmStream: AsyncStream<Data>
    ) {
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            do {
                try await client.connect(config: self.config)

                // Consume events for partial results in parallel
                let eventsTask = Task { [weak self] in
                    for await event in client.events {
                        guard let self, !Task.isCancelled else { return }
                        if case .partial(let text) = event {
                            await MainActor.run {
                                self.delegate?.asrStream(self, didReceivePartialText: text)
                            }
                        }
                    }
                }

                // Start serial writer — single Task, ordered drain
                let writer = Task {
                    for await chunk in pcmStream {
                        try? await client.sendPCM16LEFrame(chunk)
                    }
                }

                self.lock.withLock {
                    self.eventConsumerTask = eventsTask
                    self.pcmSendTask = writer
                    self._realtimeConnected = true
                }
                return true
            } catch {
                // Don't propagate delegate errors if the task was cancelled
                // (e.g. KeyboardSessionController.cancel() raced ahead).
                guard !Task.isCancelled else { return false }
                await client.close()
                self.lock.withLock {
                    self.realtimeClient = nil
                    self._realtimeConnected = false
                }
                await MainActor.run {
                    self.delegate?.asrStream(self, didFailWithError: error)
                }
                return false
            }
        }

        lock.withLock {
            realtimeClient = client
            connectTask = task
        }
    }

    /// Send a chunk of Float32 16kHz PCM audio to the active real-time session.
    /// Thread-safe — call from any queue (e.g. audio capture callback).
    /// For WebSocket providers: converts to Int16 and enqueues to the serial writer.
    /// For OpenAI-compatible: accumulates in buffer for batch processing at finish.
    public func sendAudioChunk(_ floatPCM: Data) {
        switch config.provider {
        case .openAICompatible:
            lock.withLock {
                guard accumulatedAudioData.count + floatPCM.count <= Self.maxBatchAudioBytes else { return }
                accumulatedAudioData.append(floatPCM)
            }

        case .aliyun, .volcengine:
            let pcm16 = convertFloatSamplesToInt16PCM(floatPCM)
            guard !pcm16.isEmpty else { return }
            // Enqueue to serial writer — thread-safe, preserves FIFO order.
            // AsyncStream.Continuation.yield() is safe from any thread.
            let continuation = lock.withLock { pcmSendContinuation }
            continuation?.yield(pcm16)
        }
    }

    /// Finish the real-time streaming session and fire delegate with final result.
    /// For WebSocket providers: signals end-of-stream to the serial writer, awaits
    /// drain, then sends finishInput + awaitFinalResult.
    /// For OpenAI-compatible: batch-processes the accumulated audio buffer.
    public func finishRealtimeSession() {
        switch config.provider {
        case .openAICompatible:
            let data = lock.withLock {
                let captured = accumulatedAudioData
                accumulatedAudioData = Data()
                return captured
            }
            guard !data.isEmpty else {
                // No audio captured — same as empty speech: fire empty final
                // so KeyboardSessionController trims to idle.
                delegate?.asrStream(self, didReceiveFinalText: "")
                return
            }
            startOpenAICompatibleStreaming(audioData: data)

        case .aliyun, .volcengine:
            let (client, pendingConnectTask) = lock.withLock { (realtimeClient, connectTask) }
            guard let client else { return }

            let task = Task { [weak self] in
                guard let self else { return }
                do {
                    let connected: Bool
                    if let pendingConnectTask {
                        connected = await Self.awaitConnection(pendingConnectTask, timeoutSeconds: 5.0)
                    } else {
                        connected = self.lock.withLock { self._realtimeConnected }
                    }

                    guard connected else {
                        await client.close()
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            self.delegate?.asrStream(self, didFailWithError: ASRError.invalidAudioFormat)
                        }
                        return
                    }

                    // Signal end of PCM stream and await serial writer drain.
                    // This guarantees every chunk sent before finishInput.
                    let (continuation, sendTask) = self.lock.withLock {
                        (self.pcmSendContinuation, self.pcmSendTask)
                    }
                    continuation?.finish()
                    await sendTask?.value

                    try await client.finishInput()
                    let finalText = try await client.awaitFinalResult(timeoutSeconds: 10.0)
                    await client.close()

                    await MainActor.run {
                        self.delegate?.asrStream(self, didReceiveFinalText: finalText)
                    }
                } catch {
                    await client.close()
                    guard !Task.isCancelled else { return }
                    // finalTimeout = no speech detected → empty final
                    if let asrErr = error as? RemoteASRStreamingError, asrErr == .finalTimeout {
                        await MainActor.run {
                            self.delegate?.asrStream(self, didReceiveFinalText: "")
                        }
                    } else {
                        await MainActor.run {
                            self.delegate?.asrStream(self, didFailWithError: error)
                        }
                    }
                }
            }

            lock.withLock {
                streamingTask = task
            }
        }
    }

    private static func awaitConnection(_ connectTask: Task<Bool, Never>, timeoutSeconds: Double) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await connectTask.value
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            if !first {
                connectTask.cancel()
            }
            return first
        }
    }

    public func startStreaming(audioData: Data) {
        lock.withLock {
            streamingTask?.cancel()
            streamingTask = nil
        }

        let factorySession = session
        switch config.provider {
        case .openAICompatible:
            startOpenAICompatibleStreaming(audioData: audioData)
        case .aliyun:
            let client = AliyunRealtimeASRClient(transportFactory: { request in
                URLSessionWebSocketTransportFactory(session: factorySession).makeTransport(request: request)
            })
            startWebSocketBatchStreaming(client: client, audioData: audioData)
        case .volcengine:
            let client = VolcengineRealtimeASRClient(transportFactory: { request in
                URLSessionWebSocketTransportFactory(session: factorySession).makeTransport(request: request)
            })
            startWebSocketBatchStreaming(client: client, audioData: audioData)
        }
    }

    public func cancel() {
        let clientToClose: RemoteASRStreamingClient? = lock.withLock {
            task?.cancel()
            task = nil
            connectTask?.cancel()
            connectTask = nil
            streamingTask?.cancel()
            streamingTask = nil
            eventConsumerTask?.cancel()
            eventConsumerTask = nil

            // Terminate serial PCM writer
            pcmSendContinuation?.finish()
            pcmSendTask?.cancel()
            pcmSendTask = nil
            pcmSendContinuation = nil

            let client = realtimeClient
            realtimeClient = nil
            accumulatedAudioData = Data()
            _realtimeConnected = false
            return client
        }

        if let clientToClose {
            Task { await clientToClose.close() }
        }
    }

    // MARK: - PCM to WAV Encoding

    /// Encodes raw Float PCM data to WAV format (RIFF/WAVE, little-endian)
    func encodePCMToWAV(_ pcmData: Data) -> Data {
        guard !pcmData.isEmpty else { return Data() }

        let floatCount = pcmData.count / MemoryLayout<Float>.size
        guard floatCount > 0 else { return Data() }

        let sampleRate: UInt32 = 16000
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let blockAlign: UInt16 = numChannels * (bitsPerSample / 8)
        let byteRate: UInt32 = sampleRate * UInt32(blockAlign)
        let dataSize = UInt32(floatCount * 2)
        let fileSize = 36 + dataSize

        var wavData = Data(count: 44 + Int(dataSize))
        wavData.withUnsafeMutableBytes { rawOut in
            guard let base = rawOut.baseAddress else { return }

            func writeASCII(_ bytes: (UInt8, UInt8, UInt8, UInt8), at offset: Int) {
                base.storeBytes(of: bytes.0, toByteOffset: offset, as: UInt8.self)
                base.storeBytes(of: bytes.1, toByteOffset: offset + 1, as: UInt8.self)
                base.storeBytes(of: bytes.2, toByteOffset: offset + 2, as: UInt8.self)
                base.storeBytes(of: bytes.3, toByteOffset: offset + 3, as: UInt8.self)
            }

            func writeLE<T: FixedWidthInteger>(_ value: T, at offset: Int) {
                var littleEndian = value.littleEndian
                withUnsafeBytes(of: &littleEndian) { src in
                    base.advanced(by: offset).copyMemory(from: src.baseAddress!, byteCount: MemoryLayout<T>.size)
                }
            }

            // RIFF header
            writeASCII((0x52, 0x49, 0x46, 0x46), at: 0) // "RIFF"
            writeLE(fileSize, at: 4)
            writeASCII((0x57, 0x41, 0x56, 0x45), at: 8) // "WAVE"

            // fmt chunk
            writeASCII((0x66, 0x6D, 0x74, 0x20), at: 12) // "fmt "
            writeLE(UInt32(16), at: 16)
            writeLE(UInt16(1), at: 20) // PCM
            writeLE(numChannels, at: 22)
            writeLE(sampleRate, at: 24)
            writeLE(byteRate, at: 28)
            writeLE(blockAlign, at: 32)
            writeLE(bitsPerSample, at: 34)

            // data chunk
            writeASCII((0x64, 0x61, 0x74, 0x61), at: 36) // "data"
            writeLE(dataSize, at: 40)

            let outSamples = base.advanced(by: 44).assumingMemoryBound(to: Int16.self)
            Self.writeFloatSamplesAsInt16LE(from: pcmData, count: floatCount, to: outSamples)
        }

        return wavData
    }

    // MARK: - Float to Int16 PCM Conversion

    /// Converts raw Float PCM samples to Int16 little-endian PCM (no WAV header).
    /// Used as input to Aliyun/Volcengine realtime WebSocket clients.
    func convertFloatSamplesToInt16PCM(_ pcmData: Data) -> Data {
        guard !pcmData.isEmpty else { return Data() }

        let floatCount = pcmData.count / MemoryLayout<Float>.size
        guard floatCount > 0 else { return Data() }

        var int16Data = Data(count: floatCount * 2)
        int16Data.withUnsafeMutableBytes { rawOut in
            guard let base = rawOut.baseAddress else { return }
            let outSamples = base.assumingMemoryBound(to: Int16.self)
            Self.writeFloatSamplesAsInt16LE(from: pcmData, count: floatCount, to: outSamples)
        }

        return int16Data
    }

    @inline(__always)
    private static func writeFloatSamplesAsInt16LE(
        from pcmData: Data,
        count floatCount: Int,
        to outSamples: UnsafeMutablePointer<Int16>
    ) {
        guard floatCount > 0 else { return }
        #if canImport(Accelerate) && _endian(little)
        var low: Float = -1.0
        var high: Float = 1.0
        var scale: Float = Float(Int16.max)
        pcmData.withUnsafeBytes { rawBuffer in
            guard let floatBase = rawBuffer.bindMemory(to: Float.self).baseAddress else { return }
            withUnsafeTemporaryAllocation(of: Float.self, capacity: floatCount) { scratch in
                guard let scratchBase = scratch.baseAddress else { return }
                let n = vDSP_Length(floatCount)
                vDSP_vclip(floatBase, 1, &low, &high, scratchBase, 1, n)
                vDSP_vsmul(scratchBase, 1, &scale, scratchBase, 1, n)
                vDSP_vfix16(scratchBase, 1, outSamples, 1, n)
            }
        }
        #else
        let scale = Float(Int16.max)
        pcmData.withUnsafeBytes { rawBuffer in
            let floatBuffer = rawBuffer.bindMemory(to: Float.self)
            for i in 0..<floatCount {
                let sample = floatBuffer[i]
                let clamped = max(-1.0, min(1.0, sample))
                outSamples[i] = Int16(clamped * scale).littleEndian
            }
        }
        #endif
    }

    public static func openAITranscriptionsEndpoint(baseURL: String) -> URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasSuffix("/v1/audio/transcriptions") || trimmed.hasSuffix("/audio/transcriptions") {
            return URL(string: trimmed)
        }
        if trimmed.hasSuffix("/v1") {
            return URL(string: "\(trimmed)/audio/transcriptions")
        }
        return URL(string: "\(trimmed)/v1/audio/transcriptions")
    }

    // MARK: - OpenAI-Compatible Streaming (HTTP multipart POST)

    private func startOpenAICompatibleStreaming(audioData: Data) {
        let wavData = encodePCMToWAV(audioData)
        guard !wavData.isEmpty else {
            delegate?.asrStream(self, didFailWithError: ASRError.invalidAudioFormat)
            return
        }

        guard let url = Self.openAITranscriptionsEndpoint(baseURL: config.baseURL) else {
            delegate?.asrStream(self, didFailWithError: ASRError.invalidURL)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")

        let boundary = UUID().uuidString
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.reserveCapacity(wavData.count + 512)
        body.append(contentsOf: "--\(boundary)\r\n".utf8)
        body.append(contentsOf: "Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".utf8)
        body.append(contentsOf: "Content-Type: audio/wav\r\n\r\n".utf8)
        body.append(wavData)
        body.append(contentsOf: "\r\n--\(boundary)\r\n".utf8)
        body.append(contentsOf: "Content-Disposition: form-data; name=\"model\"\r\n\r\n".utf8)
        body.append(contentsOf: config.model.utf8)
        body.append(contentsOf: "\r\n--\(boundary)\r\n".utf8)
        body.append(contentsOf: "Content-Disposition: form-data; name=\"response_format\"\r\n\r\n".utf8)
        body.append(contentsOf: "json\r\n--\(boundary)--\r\n".utf8)
        request.httpBody = body

        lock.withLock {
            let dataTask = session.dataTask(with: request) { [weak self] data, response, error in
                guard let self else { return }
                if let error {
                    DispatchQueue.main.async {
                        self.delegate?.asrStream(self, didFailWithError: error)
                    }
                    return
                }
                if let httpResponse = response as? HTTPURLResponse,
                   !(200...299).contains(httpResponse.statusCode) {
                    DispatchQueue.main.async {
                        self.delegate?.asrStream(self, didFailWithError: ASRError.httpError(statusCode: httpResponse.statusCode))
                    }
                    return
                }
                guard let data else {
                    DispatchQueue.main.async {
                        self.delegate?.asrStream(self, didFailWithError: ASRError.noData)
                    }
                    return
                }
                do {
                    let result = try JSONDecoder().decode(ASRResponse.self, from: data)
                    DispatchQueue.main.async {
                        self.delegate?.asrStream(self, didReceiveFinalText: result.text)
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.delegate?.asrStream(self, didFailWithError: ASRError.decodingFailed)
                    }
                }
            }
            task = dataTask
            dataTask.resume()
        }
    }

    // MARK: - WebSocket Batch Streaming (Aliyun & Volcengine)

    private func startWebSocketBatchStreaming(
        client: RemoteASRStreamingClient,
        audioData: Data
    ) {
        let pcmData = convertFloatSamplesToInt16PCM(audioData)
        guard !pcmData.isEmpty else {
            delegate?.asrStream(self, didFailWithError: ASRError.invalidAudioFormat)
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            var eventsTask: Task<Void, Never>?
            do {
                try await client.connect(config: self.config)

                // Consume events in parallel for partial results
                eventsTask = Task { [weak self] in
                    for await event in client.events {
                        guard let self, !Task.isCancelled else { return }
                        if case .partial(let text) = event {
                            await MainActor.run {
                                self.delegate?.asrStream(self, didReceivePartialText: text)
                            }
                        }
                    }
                }

                try await client.sendPCM16LEFrame(pcmData)
                try await client.finishInput()
                let finalText = try await client.awaitFinalResult(timeoutSeconds: 10.0)

                eventsTask?.cancel()
                await MainActor.run {
                    self.delegate?.asrStream(self, didReceiveFinalText: finalText)
                }
                await client.close()
            } catch {
                eventsTask?.cancel()
                guard !Task.isCancelled else {
                    await client.close()
                    return
                }
                await MainActor.run {
                    self.delegate?.asrStream(self, didFailWithError: error)
                }
                await client.close()
            }
        }

        lock.withLock {
            streamingTask = task
        }
    }
}

// MARK: - ASR Error

public enum ASRError: LocalizedError {
    case invalidURL
    case invalidRequest
    case invalidAudioFormat
    case noData
    case decodingFailed
    case httpError(statusCode: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid ASR endpoint URL"
        case .invalidRequest: return "Invalid ASR request"
        case .invalidAudioFormat: return "Invalid audio format for encoding"
        case .noData: return "No data received from ASR"
        case .decodingFailed: return "Failed to decode ASR response"
        case .httpError(let statusCode): return "ASR request failed with HTTP \(statusCode)"
        }
    }
}

// MARK: - ASR Response

private struct ASRResponse: Codable {
    let text: String
}