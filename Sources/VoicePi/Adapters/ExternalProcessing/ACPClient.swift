import Foundation

actor ACPClient {
    private struct ActiveTurn {
        let sessionID: String
        let permissionPolicy: ACPPermissionPolicy
        var accumulatedText: String = ""
        var lastEmittedStatus: String?
        let onProgress: (@Sendable (ExternalProcessorProgressEvent) -> Void)?
    }

    private struct TurnWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private let transport: any ACPTransport
    private let clientInfo: ACPClientInfo
    private var nextRequestID: Int = 1
    private var pendingRequests: [ACPRequestID: CheckedContinuation<Data, Error>] = [:]
    private var readerTask: Task<Void, Never>?
    private var isConnected = false
    private var isClosed = false
    private var initializeResult: ACPInitializeResult?
    private var isRunningTurn = false
    private var turnWaiters: [TurnWaiter] = []
    private var activeTurn: ActiveTurn?

    init(
        transport: any ACPTransport,
        clientInfo: ACPClientInfo = ACPClientInfo(name: "voicepi", title: "VoicePi", version: "1.0")
    ) {
        self.transport = transport
        self.clientInfo = clientInfo
    }

    func cachedInitializeResult() -> ACPInitializeResult? {
        initializeResult
    }

    func connect(timeout: Duration = .seconds(20)) async throws -> ACPInitializeResult {
        guard !isClosed else {
            throw ACPWireError.cancelled
        }

        if isConnected, let initializeResult, await transport.isAlive() {
            return initializeResult
        }

        do {
            try await transport.start()
            startReaderLoopIfNeeded()

            let params = ACPInitializeParams(
                protocolVersion: 1,
                clientCapabilities: ACPClientCapabilities(
                    fs: ACPClientFileSystemCapabilities(
                        readTextFile: false,
                        writeTextFile: false
                    ),
                    terminal: false
                ),
                clientInfo: clientInfo
            )
            let result: ACPInitializeResult = try await sendRequest(
                method: "initialize",
                params: params,
                timeout: timeout
            )
            isConnected = true
            initializeResult = result
            return result
        } catch {
            await close()
            throw error
        }
    }

    func runPrompt(
        cwd: String,
        promptText: String,
        permissionPolicy: ACPPermissionPolicy,
        model: String? = nil,
        timeout: Duration = .seconds(120),
        onProgress: (@Sendable (ExternalProcessorProgressEvent) -> Void)? = nil
    ) async throws -> String {
        guard isConnected, !isClosed else {
            throw ACPWireError.protocolViolation("ACP client is not connected.")
        }

        try await acquireTurnSlot()
        defer {
            activeTurn = nil
            releaseTurnSlot()
        }

        guard isConnected, !isClosed else {
            throw ACPWireError.protocolViolation("ACP client disconnected before turn started.")
        }

        let sessionResult: ACPSessionNewResult
        do {
            sessionResult = try await sendRequest(
                method: "session/new",
                params: ACPSessionNewParams(cwd: cwd, mcpServers: []),
                timeout: timeout
            )
        } catch {
            if Self.requiresConnectionReset(after: error) {
                await close()
            }
            throw error
        }

        let sessionID = sessionResult.sessionId
        try await applyRequestedModelIfNeeded(
            model,
            sessionID: sessionID,
            configOptions: sessionResult.configOptions,
            timeout: timeout
        )

        activeTurn = ActiveTurn(
            sessionID: sessionID,
            permissionPolicy: permissionPolicy,
            onProgress: onProgress
        )

        do {
            let _: ACPSessionPromptResult = try await sendRequest(
                method: "session/prompt",
                params: ACPSessionPromptParams(
                    sessionId: sessionID,
                    prompt: [.text(promptText)]
                ),
                timeout: timeout
            )
            return activeTurn?.accumulatedText ?? ""
        } catch {
            if Self.isCancellationOrTimeout(error) {
                await sendCancelNotificationBestEffort(sessionID: sessionID)
                activeTurn = nil
                await close()
            } else if Self.requiresConnectionReset(after: error) {
                activeTurn = nil
                await close()
            }
            throw error
        }
    }

    func isHealthy() async -> Bool {
        guard isConnected, !isClosed else {
            return false
        }
        return await transport.isAlive()
    }

    func close() async {
        isClosed = true
        isConnected = false
        activeTurn = nil

        let currentReaderTask = readerTask
        readerTask = nil
        currentReaderTask?.cancel()

        failAllPendingRequests(with: ACPWireError.cancelled)
        failAllTurnWaiters(with: ACPWireError.cancelled)

        await transport.terminate()
    }

    nonisolated func closeSynchronously() {
        transport.terminateSynchronously()
    }

    private func applyRequestedModelIfNeeded(
        _ requestedModel: String?,
        sessionID: String,
        configOptions: [ACPSessionConfigOption]?,
        timeout: Duration
    ) async throws {
        let plan = try ACPSessionModelSelector.planSelection(
            requestedModel: requestedModel,
            configOptions: configOptions
        )

        guard case .setConfigOption(let configId, let value) = plan else {
            return
        }

        let response: ACPSessionSetConfigOptionResult
        do {
            response = try await sendRequest(
                method: "session/set_config_option",
                params: ACPSessionSetConfigOptionParams(
                    sessionId: sessionID,
                    configId: configId,
                    value: value
                ),
                timeout: timeout
            )
        } catch {
            if Self.requiresConnectionReset(after: error) {
                await close()
            }
            throw error
        }

        try ACPSessionModelSelector.confirmSelection(
            configId: configId,
            expectedValue: value,
            response: response
        )
    }

    private func startReaderLoopIfNeeded() {
        guard readerTask == nil else { return }
        readerTask = Task { [weak self] in
            await self?.runReaderLoop()
        }
    }

    private func runReaderLoop() async {
        var terminalError: Error?
        do {
            for try await lineData in transport.incomingLines {
                if Task.isCancelled {
                    break
                }
                await handleIncomingLine(lineData)
            }
        } catch {
            terminalError = error
        }
        await handleReaderTerminated(error: terminalError)
    }

    private func handleIncomingLine(_ lineData: Data) async {
        let message: ACPIncomingMessage
        do {
            message = try ACPNDJSONCodec.decodeIncomingMessage(from: lineData)
        } catch {
            if !isConnected {
                failAllPendingRequests(with: error)
            }
            return
        }

        switch message {
        case .response(let id, let resultData, let rpcError):
            guard let continuation = pendingRequests.removeValue(forKey: id) else {
                return
            }
            if let rpcError {
                continuation.resume(
                    throwing: ACPWireError.rpcError(code: rpcError.code, message: rpcError.message)
                )
            } else {
                continuation.resume(returning: resultData ?? Data("{}".utf8))
            }

        case .notification(let method, let paramsData):
            handleNotification(method: method, paramsData: paramsData)

        case .serverRequest(let id, let method, let paramsData):
            await handleServerRequest(id: id, method: method, paramsData: paramsData)
        }
    }

    private func handleNotification(method: String, paramsData: Data?) {
        guard method == "session/update", let paramsData else {
            return
        }
        guard let updateParams = try? JSONDecoder().decode(ACPSessionUpdateParams.self, from: paramsData) else {
            return
        }
        guard var turn = activeTurn else {
            return
        }
        if let sessionID = updateParams.sessionId, sessionID != turn.sessionID {
            return
        }

        switch updateParams.update {
        case .agentMessageChunk(let chunk):
            guard !chunk.isEmpty else { return }
            turn.lastEmittedStatus = nil
            turn.accumulatedText.append(chunk)
            activeTurn = turn
            turn.onProgress?(.textDelta(accumulatedText: turn.accumulatedText))

        case .agentThoughtChunk:
            let statusText = "Thinking…"
            if turn.lastEmittedStatus != statusText {
                turn.lastEmittedStatus = statusText
                activeTurn = turn
                turn.onProgress?(.status(statusText))
            }

        case .toolCall(let title, let kind, _):
            let label = Self.toolCallDisplayLabel(title: title, kind: kind)
            let statusText = "Using \(label)…"
            if turn.lastEmittedStatus != statusText {
                turn.lastEmittedStatus = statusText
                activeTurn = turn
                turn.onProgress?(.status(statusText))
            }

        case .other:
            break
        }
    }

    private func handleServerRequest(
        id: ACPRequestID,
        method: String,
        paramsData: Data?
    ) async {
        if method == "session/request_permission" {
            let rawParams = paramsData ?? Data("{}".utf8)
            guard let params = try? JSONDecoder().decode(ACPPermissionRequestParams.self, from: rawParams) else {
                await sendErrorResponse(
                    id: id,
                    code: -32602,
                    message: "Invalid permission request parameters"
                )
                return
            }

            let policy = activeTurn?.permissionPolicy ?? .denyAll
            let outcome = ACPPermissionDecisionResolver.resolve(params: params, policy: policy)
            let response = ACPJSONRPCResponse(
                id: id,
                result: ACPPermissionResponseResult(outcome: outcome)
            )
            if let encoded = try? ACPNDJSONCodec.encodeLine(response) {
                try? await transport.send(encoded)
            }
            return
        }

        await sendErrorResponse(
            id: id,
            code: -32601,
            message: "Method not supported by VoicePi"
        )
    }

    private func sendErrorResponse(
        id: ACPRequestID,
        code: Int,
        message: String
    ) async {
        let errorResponse = ACPJSONRPCErrorResponse(
            id: id,
            error: ACPJSONRPCErrorPayload(code: code, message: message)
        )
        if let encoded = try? ACPNDJSONCodec.encodeLine(errorResponse) {
            try? await transport.send(encoded)
        }
    }

    private func handleReaderTerminated(error: Error?) async {
        isConnected = false
        readerTask = nil

        let failureError: Error
        if let error {
            failureError = error
        } else if isClosed {
            failureError = ACPWireError.cancelled
        } else {
            let stderr = await transport.stderrSnapshot()
            failureError = ACPWireError.processTerminated(0, stderr: stderr)
        }

        failAllPendingRequests(with: failureError)
        failAllTurnWaiters(with: failureError)
    }

    private func sendRequest<Params: Encodable & Sendable, Result: Decodable>(
        method: String,
        params: Params,
        timeout: Duration
    ) async throws -> Result {
        let resultData = try await sendRawRequest(
            method: method,
            params: params,
            timeout: timeout
        )
        do {
            return try JSONDecoder().decode(Result.self, from: resultData)
        } catch {
            throw ACPWireError.invalidJSON(
                "Failed to decode ACP \(method) response: \(error.localizedDescription)"
            )
        }
    }

    private func sendRawRequest<Params: Encodable & Sendable>(
        method: String,
        params: Params,
        timeout: Duration
    ) async throws -> Data {
        guard !isClosed else {
            throw ACPWireError.cancelled
        }
        if Task.isCancelled {
            throw ACPWireError.cancelled
        }

        let requestID = ACPRequestID.int(nextRequestID)
        nextRequestID += 1

        let request = ACPJSONRPCRequest(
            id: requestID,
            method: method,
            params: params
        )
        let encodedLine = try ACPNDJSONCodec.encodeLine(request)

        let timeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            await self?.failPendingRequest(id: requestID, error: ACPWireError.timeout)
        }
        defer {
            timeoutTask.cancel()
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                if isClosed || Task.isCancelled {
                    continuation.resume(throwing: ACPWireError.cancelled)
                    return
                }

                pendingRequests[requestID] = continuation
                let transport = self.transport
                Task { [weak self] in
                    do {
                        try await transport.send(encodedLine)
                    } catch {
                        await self?.failPendingRequest(id: requestID, error: error)
                    }
                }
            }
        } onCancel: {
            Task { [weak self] in
                await self?.failPendingRequest(id: requestID, error: ACPWireError.cancelled)
            }
        }
    }

    private func sendCancelNotificationBestEffort(sessionID: String) async {
        let notification = ACPJSONRPCNotification(
            method: "session/cancel",
            params: ACPSessionCancelParams(sessionId: sessionID)
        )
        guard let encoded = try? ACPNDJSONCodec.encodeLine(notification) else {
            return
        }
        let transport = self.transport
        await Task {
            try? await transport.send(encoded)
        }.value
    }

    private func failPendingRequest(id: ACPRequestID, error: Error) {
        guard let continuation = pendingRequests.removeValue(forKey: id) else {
            return
        }
        continuation.resume(throwing: error)
    }

    private func failAllPendingRequests(with error: Error) {
        guard !pendingRequests.isEmpty else { return }
        let continuations = Array(pendingRequests.values)
        pendingRequests.removeAll()
        for continuation in continuations {
            continuation.resume(throwing: error)
        }
    }

    private func acquireTurnSlot() async throws {
        if !isRunningTurn {
            isRunningTurn = true
            return
        }

        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if isClosed || Task.isCancelled {
                    continuation.resume(throwing: ACPWireError.cancelled)
                    return
                }
                if !isRunningTurn {
                    isRunningTurn = true
                    continuation.resume()
                    return
                }
                turnWaiters.append(TurnWaiter(id: waiterID, continuation: continuation))
            }
        } onCancel: {
            Task { [weak self] in
                await self?.cancelTurnWaiter(id: waiterID)
            }
        }
    }

    private func cancelTurnWaiter(id: UUID) {
        guard let index = turnWaiters.firstIndex(where: { $0.id == id }) else {
            return
        }
        let waiter = turnWaiters.remove(at: index)
        waiter.continuation.resume(throwing: ACPWireError.cancelled)
    }

    private func releaseTurnSlot() {
        if !turnWaiters.isEmpty {
            let next = turnWaiters.removeFirst()
            next.continuation.resume()
        } else {
            isRunningTurn = false
        }
    }

    private func failAllTurnWaiters(with error: Error) {
        guard !turnWaiters.isEmpty else { return }
        let waiters = turnWaiters
        turnWaiters.removeAll()
        for waiter in waiters {
            waiter.continuation.resume(throwing: error)
        }
    }

    private static func toolCallDisplayLabel(title: String?, kind: String?) -> String {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if let kind = kind?.trimmingCharacters(in: .whitespacesAndNewlines), !kind.isEmpty {
            return kind
        }
        return "tool"
    }

    private static func isCancellationOrTimeout(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let wireError = error as? ACPWireError {
            switch wireError {
            case .cancelled, .timeout:
                return true
            default:
                return false
            }
        }
        return false
    }

    private static func requiresConnectionReset(after error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let wireError = error as? ACPWireError {
            switch wireError {
            case .rpcError:
                return false
            case .cancelled, .timeout, .processTerminated, .launchFailed, .protocolViolation, .invalidJSON:
                return true
            }
        }
        return true
    }
}
