import Foundation

// MARK: - Aliyun Realtime ASR Client

/// Aliyun DashScope realtime ASR WebSocket client.
/// Ported from macOS Sources/VoicePi/Adapters/ASR/AliyunRealtimeASRStreamingClient.swift.
///
/// Adaptations:
/// - connect(configuration: RemoteASRConfiguration, backend: ASRBackend, language: SupportedLanguage)
///   → connect(config: ASRConfig). Language is hardcoded (zh-CN) at protocol level
///   — macOS already ignores `language` (`_ = language`). Behaviorally equivalent.
/// - ASRBackend guard removed — provider type is self-evident from class.
/// - RemoteASRClientError refs replaced with literal messages (config validation inlined).
/// - RemoteASRConfiguration field access → ASRConfig inline trimming.

actor AliyunRealtimeASRClient: RemoteASRStreamingClient {
    typealias TransportFactory = @Sendable (URLRequest) async throws -> WebSocketTransport

    private enum State: Equatable {
        case idle
        case connecting
        case connected
        case finishing
        case finished
        case failed
        case cancelled
    }

    nonisolated let events: AsyncStream<RemoteASRStreamEvent>

    private let eventsContinuation: AsyncStream<RemoteASRStreamEvent>.Continuation
    private let transportFactory: TransportFactory
    private let clock: RealtimeClock
    private let connectTimeoutSeconds: Double

    private var state: State = .idle
    private var transport: WebSocketTransport?
    private var receiveTask: Task<Void, Never>?
    private var taskID: String = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private var pendingPCMBuffer = Data()
    private var latestPartialText = ""
    private var pendingSentenceText = ""
    private var sentenceEndResultsByTime: [Int: String] = [:]
    private var cachedFinalizedTranscript = ""
    private var finalText: String?
    private var terminalError: RemoteASRStreamingError?
    private var finalResultContinuations: [CheckedContinuation<String, Error>] = []
    private var finishSent = false
    private var eventsFinished = false

    init(
        transportFactory: @escaping TransportFactory = { request in
            URLSessionWebSocketTransportFactory().makeTransport(request: request)
        },
        clock: RealtimeClock = SystemRealtimeClock(),
        connectTimeoutSeconds: Double = 2.0
    ) {
        var continuation: AsyncStream<RemoteASRStreamEvent>.Continuation!
        self.events = AsyncStream { continuation = $0 }
        self.eventsContinuation = continuation
        self.transportFactory = transportFactory
        self.clock = clock
        self.connectTimeoutSeconds = connectTimeoutSeconds
    }

    // MARK: Adapted — iOS-native connect(config:)

    func connect(config: ASRConfig) async throws {
        guard state == .idle, !eventsFinished else {
            throw RemoteASRStreamingError.protocolError("invalidState")
        }

        guard config.isConfigured else {
            throw RemoteASRStreamingError.connectFailed("ASR not configured")
        }

        let trimmedBaseURL = config.baseURL.trimmingCharacters(in: .whitespaces)
        guard !trimmedBaseURL.isEmpty,
              URL(string: trimmedBaseURL) != nil else {
            throw RemoteASRStreamingError.connectFailed("Invalid ASR base URL")
        }

        resetSessionStateForConnect()
        state = .connecting

        let endpoint: URL
        do {
            endpoint = try AliyunRealtimeProtocol.normalizeWebSocketEndpoint(from: trimmedBaseURL)
        } catch {
            state = .failed
            throw RemoteASRStreamingError.connectFailed(error.localizedDescription)
        }

        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 20
        for (header, value) in AliyunRealtimeProtocol.makeHandshakeHeaders(
            apiKey: config.apiKey.trimmingCharacters(in: .whitespaces),
            workspace: nil
        ) {
            request.setValue(value, forHTTPHeaderField: header)
        }

        do {
            transport = try await transportFactory(request)
        } catch {
            let mapped = RealtimeASRStreamingErrorMapper.mapConnectError(error)
            state = mapped == .cancelled ? .cancelled : .failed
            terminalError = mapped
            throw mapped
        }

        do {
            guard let transport else {
                throw RemoteASRStreamingError.connectFailed("Realtime transport unavailable.")
            }
            let startMessage = try AliyunRealtimeProtocol.makeStartMessage(
                taskID: taskID,
                model: config.model.trimmingCharacters(in: .whitespaces)
            )
            try await sendStartAndWaitForAck(
                transport: transport,
                startMessage: startMessage,
                timeoutSeconds: connectTimeoutSeconds
            )
        } catch {
            let mapped = RealtimeASRStreamingErrorMapper.mapConnectError(error)
            state = mapped == .cancelled ? .cancelled : .failed
            terminalError = mapped
            cleanupTransport(code: .goingAway)
            throw mapped
        }

        state = .connected
        receiveTask = Task { [weak self] in
            await self?.receiveLoop()
        }
    }

    // MARK: Unchanged — send / finish / await / close

    func sendPCM16LEFrame(_ frame: Data) async throws {
        guard state == .connected else {
            throw RemoteASRStreamingError.protocolError("invalidState")
        }

        guard !finishSent else {
            throw RemoteASRStreamingError.protocolError("invalidState")
        }

        let chunks = AliyunRealtimeProtocol.appendAndChunkPCM(
            pending: &pendingPCMBuffer,
            incoming: frame,
            flushTail: false
        )
        guard !chunks.isEmpty else { return }
        guard let transport else {
            let mapped = RemoteASRStreamingError.streamSendFailed("Realtime transport unavailable.")
            terminalError = mapped
            state = .failed
            emit(event: .protocolError(message: mapped.localizedDescription))
            finishEventsIfNeeded()
            throw mapped
        }

        do {
            for chunk in chunks {
                try await transport.sendBinary(chunk)
            }
        } catch {
            let mapped = RemoteASRStreamingError.streamSendFailed(error.localizedDescription)
            terminalError = mapped
            state = .failed
            emit(event: .protocolError(message: mapped.localizedDescription))
            finishEventsIfNeeded()
            cleanupTransport(code: .goingAway)
            throw mapped
        }
    }

    func finishInput() async throws {
        guard state == .connected || state == .finishing || state == .finished else {
            throw RemoteASRStreamingError.protocolError("invalidState")
        }

        if finishSent {
            return
        }

        do {
            guard let transport else {
                throw RemoteASRStreamingError.streamSendFailed("Realtime transport unavailable.")
            }
            let tailChunks = AliyunRealtimeProtocol.appendAndChunkPCM(
                pending: &pendingPCMBuffer,
                incoming: Data(),
                flushTail: true
            )
            for chunk in tailChunks {
                try await transport.sendBinary(chunk)
            }

            let finishMessage = try AliyunRealtimeProtocol.makeFinishMessage(taskID: taskID)
            try await transport.sendText(finishMessage)
        } catch {
            let mapped = RemoteASRStreamingError.streamSendFailed(error.localizedDescription)
            terminalError = mapped
            state = .failed
            emit(event: .protocolError(message: mapped.localizedDescription))
            finishEventsIfNeeded()
            cleanupTransport(code: .goingAway)
            throw mapped
        }

        finishSent = true
        state = .finishing
    }

    func awaitFinalResult(timeoutSeconds: Double) async throws -> String {
        guard finishSent else {
            throw RemoteASRStreamingError.protocolError("invalidState")
        }

        if let finalText, !finalText.isEmpty {
            return finalText
        }

        if let terminalError {
            throw terminalError
        }

        let timeoutTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.clock.sleep(seconds: max(timeoutSeconds, 0))
            } catch {
                return
            }
            await self.handleFinalWaitTimeout()
        }
        defer { timeoutTask.cancel() }

        return try await withCheckedThrowingContinuation { continuation in
            if let finalText, !finalText.isEmpty {
                continuation.resume(returning: finalText)
                return
            }
            if let terminalError {
                continuation.resume(throwing: terminalError)
                return
            }
            finalResultContinuations.append(continuation)
        }
    }

    private func handleFinalWaitTimeout() {
        guard finalText == nil, terminalError == nil else { return }
        let timeoutError = RemoteASRStreamingError.finalTimeout
        terminalError = timeoutError
        state = .failed
        resumeFinalContinuations(with: .failure(timeoutError))
        emit(event: .timeout(kind: "final"))
        finishEventsIfNeeded()
        cleanupTransport(code: .goingAway)
    }

    private func resumeFinalContinuations(with result: Result<String, Error>) {
        guard !finalResultContinuations.isEmpty else { return }
        let continuations = finalResultContinuations
        finalResultContinuations.removeAll(keepingCapacity: false)
        for continuation in continuations {
            continuation.resume(with: result)
        }
    }

    func close() async {
        if state == .connecting {
            state = .cancelled
            terminalError = .cancelled
        } else if state == .connected || state == .finishing {
            state = .cancelled
            terminalError = .cancelled
        }

        resumeFinalContinuations(with: .failure(RemoteASRStreamingError.cancelled))
        receiveTask?.cancel()
        receiveTask = nil
        cleanupTransport(code: .normalClosure)
        finishEventsIfNeeded()
    }

    // MARK: Private — unchanged from macOS

    private func resetSessionStateForConnect() {
        resumeFinalContinuations(with: .failure(RemoteASRStreamingError.cancelled))
        receiveTask?.cancel()
        receiveTask = nil
        cleanupTransport(code: .normalClosure)

        taskID = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        pendingPCMBuffer.removeAll(keepingCapacity: true)
        latestPartialText = ""
        pendingSentenceText = ""
        sentenceEndResultsByTime.removeAll(keepingCapacity: false)
        cachedFinalizedTranscript = ""
        finalText = nil
        terminalError = nil
        finishSent = false
    }

    private func cleanupTransport(code: URLSessionWebSocketTask.CloseCode) {
        transport?.cancel(code: code, reason: nil)
        transport = nil
    }

    private func sendStartAndWaitForAck(
        transport: WebSocketTransport,
        startMessage: String,
        timeoutSeconds: Double
    ) async throws {
        let realtimeClock = clock
        let message: URLSessionWebSocketTask.Message = try await withThrowingTaskGroup(of: URLSessionWebSocketTask.Message.self) { group in
            group.addTask {
                try await transport.sendText(startMessage)
                return try await transport.receive()
            }
            group.addTask {
                try await realtimeClock.sleep(seconds: timeoutSeconds)
                transport.cancel(code: .goingAway, reason: nil)
                throw RemoteASRStreamingError.connectFailed("timeout")
            }

            do {
                guard let first = try await group.next() else {
                    transport.cancel(code: .goingAway, reason: nil)
                    throw RemoteASRStreamingError.connectFailed("timeout")
                }
                group.cancelAll()
                return first
            } catch {
                transport.cancel(code: .goingAway, reason: nil)
                group.cancelAll()
                throw error
            }
        }

        guard case .string(let text) = message else {
            throw RemoteASRStreamingError.protocolError("Expected task-started ack before streaming.")
        }

        let event = try AliyunRealtimeProtocol.parseServerMessage(text)
        switch event {
        case .taskStarted:
            return
        case .taskFailed(_, let code, let message):
            throw RemoteASRStreamingError.protocolError("\(code): \(message)")
        default:
            throw RemoteASRStreamingError.protocolError("Expected task-started ack before streaming.")
        }
    }

    private func receiveLoop() async {
        while !Task.isCancelled {
            guard let transport else { return }

            do {
                let message = try await transport.receive()
                try await handleIncomingMessage(message)
            } catch is CancellationError {
                return
            } catch let error as RemoteASRStreamingError {
                handleTerminalError(error)
                return
            } catch {
                if case .cancelled = terminalError {
                    return
                }
                let mapped = RemoteASRStreamingError.serverClosed(error.localizedDescription)
                handleTerminalError(mapped)
                return
            }
        }
    }

    private func handleIncomingMessage(_ message: URLSessionWebSocketTask.Message) async throws {
        switch message {
        case .string(let text):
            let event = try AliyunRealtimeProtocol.parseServerMessage(text)
            switch event {
            case .taskStarted:
                return
            case .resultGenerated(let text, let endTime, let isHeartbeat):
                guard !isHeartbeat else { return }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }

                let composed = composeLiveTranscript(latestChunk: trimmed, endTime: endTime)
                guard !composed.isEmpty else { return }
                guard composed != latestPartialText else { return }

                latestPartialText = composed
                emit(event: .partial(text: composed))
            case .taskFinished:
                let resolved = try resolveFinalText()
                finalText = resolved
                state = .finished
                resumeFinalContinuations(with: .success(resolved))
                emit(event: .final(text: resolved))
                finishEventsIfNeeded()
                cleanupTransport(code: .normalClosure)
            case .taskFailed(_, let code, let message):
                throw RemoteASRStreamingError.protocolError("\(code): \(message)")
            }
        case .data:
            throw RemoteASRStreamingError.protocolError("Unexpected binary message from realtime ASR server.")
        @unknown default:
            throw RemoteASRStreamingError.protocolError("Unexpected websocket message from realtime ASR server.")
        }
    }

    private func composeLiveTranscript(latestChunk: String, endTime: Int?) -> String {
        if let endTime {
            sentenceEndResultsByTime[endTime] = latestChunk
            pendingSentenceText = ""
            rebuildCachedFinalizedTranscript()
            return cachedFinalizedTranscript
        }

        pendingSentenceText = RealtimeTranscriptComposer.merge(
            cumulative: pendingSentenceText,
            incoming: latestChunk
        )

        guard !cachedFinalizedTranscript.isEmpty else {
            return pendingSentenceText
        }

        return RealtimeTranscriptComposer.merge(
            cumulative: cachedFinalizedTranscript,
            incoming: pendingSentenceText
        )
    }

    private func rebuildCachedFinalizedTranscript() {
        let orderedFinalSegments = sentenceEndResultsByTime.keys
            .sorted()
            .compactMap { sentenceEndResultsByTime[$0] }
        cachedFinalizedTranscript = RealtimeTranscriptComposer.joinWithSpace(orderedFinalSegments)
    }

    private func resolveFinalText() throws -> String {
        let finalized = cachedFinalizedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !finalized.isEmpty {
            return finalized
        }

        let fallback = latestPartialText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty {
            return fallback
        }

        return ""
    }

    private func handleTerminalError(_ error: RemoteASRStreamingError) {
        guard finalText == nil else { return }
        guard terminalError == nil else { return }
        terminalError = error
        resumeFinalContinuations(with: .failure(error))

        switch error {
        case .cancelled:
            state = .cancelled
        case .serverClosed(let reason):
            state = .failed
            emit(event: .closedByServer(code: .goingAway, reason: reason))
        case .finalTimeout:
            state = .failed
            emit(event: .timeout(kind: "final"))
        default:
            state = .failed
            emit(event: .protocolError(message: error.localizedDescription))
        }

        finishEventsIfNeeded()
        cleanupTransport(code: .goingAway)
    }

    private func emit(event: RemoteASRStreamEvent) {
        guard !eventsFinished else { return }
        eventsContinuation.yield(event)
    }

    private func finishEventsIfNeeded() {
        guard !eventsFinished else { return }
        eventsFinished = true
        eventsContinuation.finish()
    }
}
