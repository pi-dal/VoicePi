import Foundation
import os
import Testing
@testable import VoicePi

struct ACPClientTests {
    @Test
    func clientRunsInitializeSessionAndStreamingPromptWithProgressEvents() async throws {
        let transport = MockACPTransport { transport, lineData in
            let message = parseJSONObject(lineData)
            guard let method = message["method"] as? String else { return }

            switch method {
            case "initialize":
                transport.enqueueRPCResult(
                    id: message["id"] ?? 1,
                    result: [
                        "protocolVersion": 1,
                        "agentInfo": ["name": "mock-agent", "title": "Mock Agent", "version": "2.1.0"]
                    ]
                )
            case "session/new":
                transport.enqueueRPCResult(id: message["id"] ?? 2, result: ["sessionId": "sess-1"])
            case "session/prompt":
                transport.enqueueSessionUpdate(
                    sessionID: "sess-1",
                    update: ["sessionUpdate": "agent_thought_chunk", "content": ["type": "text", "text": "step 1"]]
                )
                transport.enqueueSessionUpdate(
                    sessionID: "sess-1",
                    update: ["sessionUpdate": "agent_thought_chunk", "content": ["type": "text", "text": "step 2"]]
                )
                transport.enqueueSessionUpdate(
                    sessionID: "sess-1",
                    update: ["sessionUpdate": "tool_call", "title": "Read file", "kind": "read", "status": "in_progress"]
                )
                transport.enqueueSessionUpdate(
                    sessionID: "sess-1",
                    update: ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "Hello, "]]
                )
                transport.enqueueSessionUpdate(
                    sessionID: "sess-1",
                    update: ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "VoicePi!"]]
                )
                transport.enqueueRPCResult(id: message["id"] ?? 3, result: ["stopReason": "end_turn"])
            default:
                break
            }
        }

        let client = ACPClient(transport: transport)
        let initResult = try await client.connect(timeout: .seconds(5))
        #expect(initResult.protocolVersion == 1)
        #expect(initResult.agentInfo?.name == "mock-agent")

        let recordedEvents = OSAllocatedUnfairLock<[ExternalProcessorProgressEvent]>(initialState: [])
        let output = try await client.runPrompt(
            cwd: "/tmp",
            promptText: "Clean this up.",
            permissionPolicy: .denyAll,
            timeout: .seconds(5),
            onProgress: { event in
                recordedEvents.withLock { $0.append(event) }
            }
        )

        #expect(output == "Hello, VoicePi!")
        #expect(recordedEvents.withLock { $0 } == [
            .status("Thinking…"),
            .status("Using Read file…"),
            .textDelta(accumulatedText: "Hello, "),
            .textDelta(accumulatedText: "Hello, VoicePi!")
        ])

        await client.close()
    }

    @Test
    func clientHandlesPermissionRequestsAccordingToPolicy() async throws {
        try await assertPermissionOutcome(policy: .denyAll, toolKind: "read", expectedOptionID: "opt-reject-once")
        try await assertPermissionOutcome(policy: .allowReadOnly, toolKind: "read", expectedOptionID: "opt-allow-once")
        try await assertPermissionOutcome(policy: .allowReadOnly, toolKind: "edit", expectedOptionID: "opt-reject-once")
        try await assertPermissionOutcome(policy: .allowReadOnly, toolKind: "execute", expectedOptionID: "opt-reject-once")
        try await assertPermissionOutcome(policy: .allowAll, toolKind: "execute", expectedOptionID: "opt-allow-once")
    }

    @Test
    func clientRejectsUnknownServerRequestWithMethodNotFoundError() async throws {
        let promptRequestID = OSAllocatedUnfairLock<Int?>(initialState: nil)

        let transport = MockACPTransport { transport, lineData in
            let message = parseJSONObject(lineData)

            if let method = message["method"] as? String {
                switch method {
                case "initialize":
                    transport.enqueueRPCResult(id: message["id"] ?? 1, result: ["protocolVersion": 1])
                case "session/new":
                    transport.enqueueRPCResult(id: message["id"] ?? 2, result: ["sessionId": "sess-unknown"])
                case "session/prompt":
                    promptRequestID.withLock { $0 = message["id"] as? Int }
                    transport.enqueueIncomingObject([
                        "jsonrpc": "2.0",
                        "id": "srv-fs-1",
                        "method": "fs/read_text_file",
                        "params": ["path": "/etc/hosts"]
                    ])
                default:
                    break
                }
                return
            }

            if (message["id"] as? String) == "srv-fs-1",
               let promptID = promptRequestID.withLock({ $0 }) {
                transport.enqueueSessionUpdate(
                    sessionID: "sess-unknown",
                    update: ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "Recovered cleanly"]]
                )
                transport.enqueueRPCResult(id: promptID, result: ["stopReason": "end_turn"])
            }
        }

        let client = ACPClient(transport: transport)
        _ = try await client.connect(timeout: .seconds(5))
        let output = try await client.runPrompt(
            cwd: "/tmp",
            promptText: "Hello",
            permissionPolicy: .denyAll,
            timeout: .seconds(5)
        )

        #expect(output == "Recovered cleanly")
        let errorReply = transport.sentJSONObjects().first { ($0["id"] as? String) == "srv-fs-1" }
        let errorPayload = errorReply?["error"] as? [String: Any]
        #expect((errorPayload?["code"] as? Int) == -32601)
        await client.close()
    }

    @Test
    func clientSendsSessionCancelNotificationWhenTaskIsCancelled() async throws {
        let gate = AsyncGate()

        let transport = MockACPTransport { transport, lineData in
            let message = parseJSONObject(lineData)
            guard let method = message["method"] as? String else { return }

            switch method {
            case "initialize":
                transport.enqueueRPCResult(id: message["id"] ?? 1, result: ["protocolVersion": 1])
            case "session/new":
                transport.enqueueRPCResult(id: message["id"] ?? 2, result: ["sessionId": "sess-cancel"])
            case "session/prompt":
                gate.signal()
            default:
                break
            }
        }

        let client = ACPClient(transport: transport)
        _ = try await client.connect(timeout: .seconds(5))

        let promptTask = Task {
            try await client.runPrompt(
                cwd: "/tmp",
                promptText: "Long running request",
                permissionPolicy: .denyAll,
                timeout: .seconds(30)
            )
        }

        await gate.wait()
        promptTask.cancel()

        do {
            _ = try await promptTask.value
            Issue.record("Expected cancelled ACP prompt to throw.")
        } catch let error as ACPWireError {
            #expect(error == .cancelled)
        } catch {
            Issue.record("Unexpected error type on cancellation: \(error)")
        }

        let cancelNotification = transport.sentJSONObjects().first { ($0["method"] as? String) == "session/cancel" }
        let cancelParams = cancelNotification?["params"] as? [String: Any]
        #expect((cancelParams?["sessionId"] as? String) == "sess-cancel")
        #expect(await client.isHealthy() == false)
    }

    @Test
    func connectionPoolReusesWarmClientSelfHealsEvictsOnIdleAndShutsDownSynchronously() async throws {
        let createdTransports = OSAllocatedUnfairLock<[MockACPTransport]>(initialState: [])

        let pool = ACPConnectionPool(
            transportFactory: { _ in
                let transport = MockACPTransport.standardEchoTransport(replyPrefix: "Echo: ")
                createdTransports.withLock { $0.append(transport) }
                return transport
            },
            idleTimeout: .milliseconds(80)
        )

        let key = ACPConnectionKey(executablePath: "mock-acp", arguments: ["acp"], workingDirectory: "/tmp")

        let first = try await pool.runPrompt(key: key, promptText: "One", permissionPolicy: .denyAll)
        let second = try await pool.runPrompt(key: key, promptText: "Two", permissionPolicy: .denyAll)

        #expect(first == "Echo: One")
        #expect(second == "Echo: Two")
        let transportsAfterReuse = createdTransports.withLock { $0 }
        #expect(transportsAfterReuse.count == 1)
        #expect(transportsAfterReuse[0].startCountSnapshot() == 1)
        let initCount = transportsAfterReuse[0].sentJSONObjects().filter {
            ($0["method"] as? String) == "initialize"
        }.count
        #expect(initCount == 1)

        // Broken pipe on reused client must evict and self-heal once on a fresh connection.
        transportsAfterReuse[0].failNextSend(with: ACPWireError.processTerminated(13, stderr: "broken pipe"))
        let third = try await pool.runPrompt(key: key, promptText: "Three", permissionPolicy: .denyAll)
        #expect(third == "Echo: Three")
        #expect(createdTransports.withLock { $0.count } == 2)

        // Idle timeout must evict and close the warm connection.
        try await Task.sleep(for: .milliseconds(160))
        #expect(await pool.warmConnectionCount() == 0)
        #expect(createdTransports.withLock { $0[1] }.terminateCountSnapshot() >= 1)

        // Synchronous shutdown must immediately terminate live pooled transports.
        let fourth = try await pool.runPrompt(key: key, promptText: "Four", permissionPolicy: .denyAll)
        #expect(fourth == "Echo: Four")
        let thirdTransport = createdTransports.withLock { $0[2] }
        pool.shutdownSynchronously()
        #expect(thirdTransport.syncTerminateCountSnapshot() == 1)
    }

    @Test
    func connectionPoolTestConnectionClosesEphemeralClientCleanly() async throws {
        let createdTransports = OSAllocatedUnfairLock<[MockACPTransport]>(initialState: [])

        let pool = ACPConnectionPool(
            transportFactory: { _ in
                let transport = MockACPTransport.standardEchoTransport(
                    replyPrefix: "",
                    fixedReply: "OK",
                    agentTitle: "Test Agent",
                    agentVersion: "0.9"
                )
                createdTransports.withLock { $0.append(transport) }
                return transport
            }
        )

        let key = ACPConnectionKey(executablePath: "mock-acp", arguments: [], workingDirectory: "/tmp")
        let result = try await pool.testConnection(key: key, permissionPolicy: .denyAll, timeout: .seconds(5))

        #expect(result == "Test Agent 0.9 — OK")
        #expect(await pool.warmConnectionCount() == 0)
        let transports = createdTransports.withLock { $0 }
        #expect(transports.count == 1)
        #expect(transports[0].terminateCountSnapshot() == 1)
    }

    @Test
    func refinerRoutesACPProcessorThroughPoolAndTracksInvocationState() async throws {
        let pool = ACPConnectionPool(
            transportFactory: { _ in
                MockACPTransport.standardEchoTransport(replyPrefix: "", fixedReply: "Polished transcript.")
            }
        )
        let refiner = AppControllerExternalProcessorRefiner(acpPool: pool)
        let processor = ExternalProcessorEntry(
            name: "Local ACP",
            kind: .acp,
            executablePath: "mock-acp",
            additionalArguments: [ExternalProcessorArgument(value: "acp")],
            isEnabled: true,
            acpPermissionPolicy: .allowReadOnly,
            acpWorkingDirectory: "~/Documents"
        )

        let progressEvents = OSAllocatedUnfairLock<[ExternalProcessorProgressEvent]>(initialState: [])
        let refined = try await refiner.refine(
            text: "um polished transcript",
            prompt: "Clean filler words.",
            processor: processor,
            onProgress: { event in
                progressEvents.withLock { $0.append(event) }
            }
        )

        #expect(refined == "Polished transcript.")
        #expect(await refiner.didSucceedOnLastInvocation == true)
        #expect(await refiner.lastFailureMessageOnLastInvocation == nil)
        #expect(progressEvents.withLock { $0 }.contains(.textDelta(accumulatedText: "Polished transcript.")))
        #expect(
            AppControllerExternalProcessorRefiner.resolveWorkingDirectory(for: processor)
                == ("~/Documents" as NSString).expandingTildeInPath
        )

        await refiner.shutdown()
    }

    @Test
    func stdioProcessTransportEndToEndWithPythonMockACPServer() async throws {
        let pythonPath = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonPath) else {
            return
        }

        let serverScript = #"""
import json, sys

sys.stderr.write("diagnostic boot log\n")
sys.stderr.flush()

def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()

pending_prompt_id = None
for raw_line in sys.stdin:
    line = raw_line.strip()
    if not line:
        continue
    msg = json.loads(line)
    method, msg_id = msg.get("method"), msg.get("id")
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": msg_id, "result": {"protocolVersion": 1, "agentInfo": {"name": "py-mock", "title": "PyMock", "version": "1.0"}}})
    elif method == "session/new":
        send({"jsonrpc": "2.0", "id": msg_id, "result": {"sessionId": "py-sess-1"}})
    elif method == "session/prompt":
        pending_prompt_id = msg_id
        send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "py-sess-1", "update": {"sessionUpdate": "agent_thought_chunk", "content": {"type": "text", "text": "analyzing"}}}})
        send({"jsonrpc": "2.0", "id": "perm-1", "method": "session/request_permission", "params": {"sessionId": "py-sess-1", "toolCall": {"toolCallId": "tc-1", "title": "Run shell", "kind": "execute"}, "options": [{"optionId": "allow-1", "name": "Allow", "kind": "allow_once"}, {"optionId": "reject-1", "name": "Reject", "kind": "reject_once"}]}})
    elif msg_id == "perm-1" and pending_prompt_id is not None:
        selected = msg.get("result", {}).get("outcome", {}).get("optionId", "none")
        send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "py-sess-1", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "Streamed "}}}})
        send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "py-sess-1", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": f"reply ({selected})"}}}})
        send({"jsonrpc": "2.0", "id": pending_prompt_id, "result": {"stopReason": "end_turn"}})
        pending_prompt_id = None
"""#

        let transport = ACPStdioProcessTransport(
            executablePath: pythonPath,
            arguments: ["-u", "-c", serverScript],
            workingDirectory: NSTemporaryDirectory()
        )
        let client = ACPClient(transport: transport)

        let initResult = try await client.connect(timeout: .seconds(10))
        #expect(initResult.agentInfo?.name == "py-mock")

        let events = OSAllocatedUnfairLock<[ExternalProcessorProgressEvent]>(initialState: [])
        let output = try await client.runPrompt(
            cwd: NSTemporaryDirectory(),
            promptText: "Test real pipes",
            permissionPolicy: .denyAll,
            timeout: .seconds(10),
            onProgress: { event in
                events.withLock { $0.append(event) }
            }
        )

        #expect(output == "Streamed reply (reject-1)")
        #expect(events.withLock { $0 } == [
            .status("Thinking…"),
            .textDelta(accumulatedText: "Streamed "),
            .textDelta(accumulatedText: "Streamed reply (reject-1)")
        ])
        #expect(await transport.stderrSnapshot().contains("diagnostic boot log"))

        await client.close()
        #expect(await transport.isAlive() == false)
    }

    private func assertPermissionOutcome(
        policy: ACPPermissionPolicy,
        toolKind: String,
        expectedOptionID: String
    ) async throws {
        let promptRequestID = OSAllocatedUnfairLock<Int?>(initialState: nil)

        let transport = MockACPTransport { transport, lineData in
            let message = parseJSONObject(lineData)

            if let method = message["method"] as? String {
                switch method {
                case "initialize":
                    transport.enqueueRPCResult(id: message["id"] ?? 1, result: ["protocolVersion": 1])
                case "session/new":
                    transport.enqueueRPCResult(id: message["id"] ?? 2, result: ["sessionId": "sess-perm"])
                case "session/prompt":
                    promptRequestID.withLock { $0 = message["id"] as? Int }
                    transport.enqueueIncomingObject([
                        "jsonrpc": "2.0",
                        "id": 99,
                        "method": "session/request_permission",
                        "params": [
                            "sessionId": "sess-perm",
                            "toolCall": ["toolCallId": "tc-perm", "title": "Action", "kind": toolKind],
                            "options": [
                                ["optionId": "opt-allow-once", "name": "Allow Once", "kind": "allow_once"],
                                ["optionId": "opt-reject-once", "name": "Reject Once", "kind": "reject_once"]
                            ]
                        ]
                    ])
                default:
                    break
                }
                return
            }

            if (message["id"] as? Int) == 99,
               let promptID = promptRequestID.withLock({ $0 }) {
                transport.enqueueSessionUpdate(
                    sessionID: "sess-perm",
                    update: ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "Done"]]
                )
                transport.enqueueRPCResult(id: promptID, result: ["stopReason": "end_turn"])
            }
        }

        let client = ACPClient(transport: transport)
        _ = try await client.connect(timeout: .seconds(5))
        let output = try await client.runPrompt(
            cwd: "/tmp",
            promptText: "Check permission",
            permissionPolicy: policy,
            timeout: .seconds(5)
        )
        #expect(output == "Done")

        let permissionReply = transport.sentJSONObjects().first { ($0["id"] as? Int) == 99 }
        let outcome = (permissionReply?["result"] as? [String: Any])?["outcome"] as? [String: Any]
        #expect((outcome?["outcome"] as? String) == "selected")
        #expect((outcome?["optionId"] as? String) == expectedOptionID)
        await client.close()
    }
}

private func parseJSONObject(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

private final class AsyncGate: @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var signaled = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    func signal() {
        let waiters = lock.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.signaled = true
            let current = state.waiters
            state.waiters.removeAll()
            return current
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let shouldResumeNow = lock.withLock { state -> Bool in
                if state.signaled {
                    return true
                }
                state.waiters.append(continuation)
                return false
            }
            if shouldResumeNow {
                continuation.resume()
            }
        }
    }
}

private final class MockACPTransport: ACPTransport, @unchecked Sendable {
    typealias SendHandler = @Sendable (MockACPTransport, Data) throws -> Void

    private struct State: @unchecked Sendable {
        var startCount = 0
        var terminateCount = 0
        var syncTerminateCount = 0
        var alive = false
        var stderrText = ""
        var sentLines: [Data] = []
        var failNextSendError: Error?
        var streamFinished = false
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: State())
    private let onSend: SendHandler?
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    let incomingLines: AsyncThrowingStream<Data, Error>

    init(onSend: SendHandler? = nil) {
        self.onSend = onSend
        var streamContinuation: AsyncThrowingStream<Data, Error>.Continuation!
        self.incomingLines = AsyncThrowingStream { streamContinuation = $0 }
        self.continuation = streamContinuation
    }

    static func standardEchoTransport(
        replyPrefix: String,
        fixedReply: String? = nil,
        agentTitle: String? = nil,
        agentVersion: String? = nil
    ) -> MockACPTransport {
        MockACPTransport { transport, lineData in
            let message = parseJSONObject(lineData)
            guard let method = message["method"] as? String else { return }

            switch method {
            case "initialize":
                var result: [String: Any] = ["protocolVersion": 1]
                if let agentTitle {
                    var info: [String: Any] = ["name": "mock", "title": agentTitle]
                    if let agentVersion {
                        info["version"] = agentVersion
                    }
                    result["agentInfo"] = info
                }
                transport.enqueueRPCResult(id: message["id"] ?? 1, result: result)
            case "session/new":
                transport.enqueueRPCResult(id: message["id"] ?? 2, result: ["sessionId": "sess-echo"])
            case "session/prompt":
                let params = message["params"] as? [String: Any]
                let blocks = params?["prompt"] as? [[String: Any]]
                let promptText = blocks?.first?["text"] as? String ?? ""
                let reply = fixedReply ?? "\(replyPrefix)\(promptText)"
                transport.enqueueSessionUpdate(
                    sessionID: "sess-echo",
                    update: ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": reply]]
                )
                transport.enqueueRPCResult(id: message["id"] ?? 3, result: ["stopReason": "end_turn"])
            default:
                break
            }
        }
    }

    func start() async throws {
        stateLock.withLock { state in
            state.startCount += 1
            state.alive = true
        }
    }

    func send(_ lineData: Data) async throws {
        let injectedError = stateLock.withLock { state -> Error? in
            if let error = state.failNextSendError {
                state.failNextSendError = nil
                state.alive = false
                return error
            }
            state.sentLines.append(lineData)
            return nil
        }

        if let injectedError {
            finishStream(throwing: injectedError)
            throw injectedError
        }

        try onSend?(self, lineData)
    }

    func stderrSnapshot() async -> String {
        stateLock.withLock { $0.stderrText }
    }

    func isAlive() async -> Bool {
        stateLock.withLock { $0.alive }
    }

    func terminate() async {
        stateLock.withLock { state in
            state.terminateCount += 1
            state.alive = false
        }
        finishStream(throwing: nil)
    }

    func terminateSynchronously() {
        stateLock.withLock { state in
            state.syncTerminateCount += 1
            state.alive = false
        }
        finishStream(throwing: nil)
    }

    func enqueueRPCResult(id: Any, result: [String: Any]) {
        enqueueIncomingObject(["jsonrpc": "2.0", "id": id, "result": result])
    }

    func enqueueSessionUpdate(sessionID: String, update: [String: Any]) {
        enqueueIncomingObject([
            "jsonrpc": "2.0",
            "method": "session/update",
            "params": ["sessionId": sessionID, "update": update]
        ])
    }

    func enqueueIncomingObject(_ object: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: []) {
            continuation.yield(data)
        }
    }

    func failNextSend(with error: Error) {
        stateLock.withLock { $0.failNextSendError = error }
    }

    func startCountSnapshot() -> Int { stateLock.withLock { $0.startCount } }
    func terminateCountSnapshot() -> Int { stateLock.withLock { $0.terminateCount } }
    func syncTerminateCountSnapshot() -> Int { stateLock.withLock { $0.syncTerminateCount } }

    func sentJSONObjects() -> [[String: Any]] {
        stateLock.withLock { $0.sentLines }.map(parseJSONObject)
    }

    private func finishStream(throwing error: Error?) {
        let shouldFinish = stateLock.withLock { state -> Bool in
            guard !state.streamFinished else { return false }
            state.streamFinished = true
            return true
        }
        guard shouldFinish else { return }
        if let error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
    }
}
