import Foundation
import Testing
@testable import VoicePi

struct ACPProtocolTests {
    // MARK: - ACPNDJSONLineBuffer

    @Test
    func lineBufferReassemblesChunkedAndSplitCRLFLines() throws {
        var buffer = ACPNDJSONLineBuffer()

        let chunk1 = Data("{\"a\":1}\n{\"b\":".utf8)
        let chunk2 = Data("2}\r".utf8)
        let chunk3 = Data("\n\n   \r\n{\"c\":3}".utf8)

        let lines1 = try buffer.append(chunk1)
        let lines2 = try buffer.append(chunk2)
        let lines3 = try buffer.append(chunk3)
        let trailing = try buffer.finish()
        let afterFinish = try buffer.finish()

        #expect(lines1.map { String(decoding: $0, as: UTF8.self) } == ["{\"a\":1}"])
        #expect(lines2.isEmpty)
        #expect(lines3.map { String(decoding: $0, as: UTF8.self) } == ["{\"b\":2}"])
        #expect(trailing.map { String(decoding: $0, as: UTF8.self) } == ["{\"c\":3}"])
        #expect(afterFinish.isEmpty)
    }

    @Test
    func lineBufferDropsBlankLinesAndHandlesNonZeroSliceIndices() throws {
        var buffer = ACPNDJSONLineBuffer()
        let raw = Data("XX\n  \t \r\n{\"ok\":true}\r\n   ".utf8)
        let slice = raw[2...]

        let lines = try buffer.append(slice)
        let trailing = try buffer.finish()

        #expect(lines.map { String(decoding: $0, as: UTF8.self) } == ["{\"ok\":true}"])
        #expect(trailing.isEmpty)
    }

    @Test
    func lineBufferEnforcesMaxLineBytesBoundary() throws {
        var exactBuffer = ACPNDJSONLineBuffer(maxLineBytes: 10)
        let exact = try exactBuffer.append(Data("1234567890\r\n".utf8))
        #expect(exact.map { String(decoding: $0, as: UTF8.self) } == ["1234567890"])

        var overflowLineBuffer = ACPNDJSONLineBuffer(maxLineBytes: 10)
        #expect(throws: ACPWireError.protocolViolation("ACP NDJSON line exceeded maximum size of 10 bytes.")) {
            _ = try overflowLineBuffer.append(Data("12345678901\n".utf8))
        }

        var overflowChunkBuffer = ACPNDJSONLineBuffer(maxLineBytes: 10)
        #expect(try overflowChunkBuffer.append(Data("123456".utf8)).isEmpty)
        #expect(throws: ACPWireError.protocolViolation("ACP NDJSON line exceeded maximum size of 10 bytes.")) {
            _ = try overflowChunkBuffer.append(Data("78901".utf8))
        }
    }

    // MARK: - ACPNDJSONCodec

    @Test
    func codecEncodesCompactSingleLineWithTrailingNewlineAndUnescapedSlashes() throws {
        let request = ACPJSONRPCRequest(
            id: .int(1),
            method: "session/prompt",
            params: ACPSessionPromptParams(
                sessionId: "sess-1",
                prompt: [.text("Line 1\nLine 2")]
            )
        )

        let encoded = try ACPNDJSONCodec.encodeLine(request)
        #expect(encoded.last == 0x0A)

        let payloadWithoutTerminator = encoded.dropLast()
        #expect(!payloadWithoutTerminator.contains(0x0A))
        #expect(!payloadWithoutTerminator.contains(0x0D))

        let encodedText = String(decoding: payloadWithoutTerminator, as: UTF8.self)
        #expect(encodedText.contains("\"jsonrpc\":\"2.0\""))
        #expect(encodedText.contains("\"method\":\"session/prompt\""))
        #expect(encodedText.contains("Line 1\\nLine 2"))
    }

    @Test
    func codecDecodesResponsesWithIntAndStringIDsAndErrors() throws {
        let intResultLine = Data(#"{"jsonrpc":"2.0","id":7,"result":{"sessionId":"s-42"}}"#.utf8)
        let intMessage = try ACPNDJSONCodec.decodeIncomingMessage(from: intResultLine)
        guard case .response(let intID, let intResult, let intError) = intMessage else {
            Issue.record("Expected response message")
            return
        }
        #expect(intID == .int(7))
        #expect(intError == nil)
        let sessionResult = try JSONDecoder().decode(ACPSessionNewResult.self, from: try #require(intResult))
        #expect(sessionResult.sessionId == "s-42")

        let errorLine = Data(
            #"{"jsonrpc":"2.0","id":"req-9","error":{"code":-32601,"message":"Method not found","data":{"extra":true}}}"#.utf8
        )
        let errorMessage = try ACPNDJSONCodec.decodeIncomingMessage(from: errorLine)
        #expect(
            errorMessage == .response(
                id: .string("req-9"),
                result: nil,
                error: ACPJSONRPCErrorPayload(code: -32601, message: "Method not found")
            )
        )
    }

    @Test
    func codecDecodesNotificationsAndServerRequests() throws {
        let notificationLine = Data(
            #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s-1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Hi"}}}}"#.utf8
        )
        let notification = try ACPNDJSONCodec.decodeIncomingMessage(from: notificationLine)
        guard case .notification(let notifMethod, let notifParams) = notification else {
            Issue.record("Expected notification")
            return
        }
        #expect(notifMethod == "session/update")
        let decodedUpdate = try JSONDecoder().decode(ACPSessionUpdateParams.self, from: try #require(notifParams))
        #expect(decodedUpdate == ACPSessionUpdateParams(sessionId: "s-1", update: .agentMessageChunk("Hi")))

        let serverRequestLine = Data(
            #"{"jsonrpc":"2.0","id":"perm-1","method":"session/request_permission","params":{"sessionId":"s-1","toolCall":{"toolCallId":"t-1","title":"Read","kind":"read"},"options":[{"optionId":"opt-1","kind":"allow_once"}]}}"#.utf8
        )
        let serverRequest = try ACPNDJSONCodec.decodeIncomingMessage(from: serverRequestLine)
        guard case .serverRequest(let reqID, let reqMethod, let reqParams) = serverRequest else {
            Issue.record("Expected server request")
            return
        }
        #expect(reqID == .string("perm-1"))
        #expect(reqMethod == "session/request_permission")
        let permissionParams = try JSONDecoder().decode(
            ACPPermissionRequestParams.self,
            from: try #require(reqParams)
        )
        #expect(permissionParams.toolCall?.kind == "read")
        #expect(permissionParams.options.first?.optionId == "opt-1")
    }

    @Test
    func codecRejectsInvalidJSONAndProtocolViolations() {
        #expect {
            _ = try ACPNDJSONCodec.decodeIncomingMessage(from: Data("{not json".utf8))
        } throws: { error in
            if case ACPWireError.invalidJSON = error { return true }
            return false
        }

        #expect(throws: ACPWireError.protocolViolation("ACP message must be a JSON object.")) {
            _ = try ACPNDJSONCodec.decodeIncomingMessage(from: Data("[1,2,3]".utf8))
        }

        #expect(throws: ACPWireError.protocolViolation("Invalid JSON-RPC request ID.")) {
            _ = try ACPNDJSONCodec.decodeIncomingMessage(
                from: Data(#"{"jsonrpc":"2.0","id":true,"result":{}}"#.utf8)
            )
        }

        #expect(throws: ACPWireError.protocolViolation("JSON-RPC message must contain id or method.")) {
            _ = try ACPNDJSONCodec.decodeIncomingMessage(
                from: Data(#"{"jsonrpc":"2.0"}"#.utf8)
            )
        }
    }

    // MARK: - Session Updates & Handshake DTOs

    @Test
    func sessionUpdateDecodesContentBlocksLegacyStringsToolCallsAndUnknownKinds() throws {
        let decoder = JSONDecoder()

        let blockMessage = try decoder.decode(
            ACPSessionUpdateParams.self,
            from: Data(
                #"{"sessionId":"s1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Hello"}}}"#.utf8
            )
        )
        #expect(blockMessage == ACPSessionUpdateParams(sessionId: "s1", update: .agentMessageChunk("Hello")))

        let legacyMessage = try decoder.decode(
            ACPSessionUpdateParams.self,
            from: Data(
                #"{"sessionId":"s1","update":{"sessionUpdate":"agent_message_chunk","content":"Legacy text"}}"#.utf8
            )
        )
        #expect(legacyMessage == ACPSessionUpdateParams(sessionId: "s1", update: .agentMessageChunk("Legacy text")))

        let blockThought = try decoder.decode(
            ACPSessionUpdateParams.self,
            from: Data(
                #"{"sessionId":"s1","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"Thinking"}}}"#.utf8
            )
        )
        #expect(blockThought == ACPSessionUpdateParams(sessionId: "s1", update: .agentThoughtChunk("Thinking")))

        let legacyThought = try decoder.decode(
            ACPSessionUpdateParams.self,
            from: Data(
                #"{"update":{"sessionUpdate":"agent_thought_chunk","content":"Legacy thought"}}"#.utf8
            )
        )
        #expect(legacyThought == ACPSessionUpdateParams(sessionId: nil, update: .agentThoughtChunk("Legacy thought")))

        let toolCall = try decoder.decode(
            ACPSessionUpdateParams.self,
            from: Data(
                #"{"sessionId":"s1","update":{"sessionUpdate":"tool_call","title":"Read file","kind":"read","status":"in_progress"}}"#.utf8
            )
        )
        #expect(
            toolCall == ACPSessionUpdateParams(
                sessionId: "s1",
                update: .toolCall(title: "Read file", kind: "read", status: "in_progress")
            )
        )

        let toolCallUpdate = try decoder.decode(
            ACPSessionUpdateParams.self,
            from: Data(
                #"{"sessionId":"s1","update":{"sessionUpdate":"tool_call_update","status":"completed"}}"#.utf8
            )
        )
        #expect(
            toolCallUpdate == ACPSessionUpdateParams(
                sessionId: "s1",
                update: .toolCall(title: nil, kind: nil, status: "completed")
            )
        )

        let unknownUpdate = try decoder.decode(
            ACPSessionUpdateParams.self,
            from: Data(
                #"{"sessionId":"s1","update":{"sessionUpdate":"plan","entries":[{"content":"step 1"}]}}"#.utf8
            )
        )
        #expect(unknownUpdate == ACPSessionUpdateParams(sessionId: "s1", update: .other(kind: "plan")))
    }

    @Test
    func initializeResultToleratesOptionalAndMissingFields() throws {
        let minimal = try JSONDecoder().decode(ACPInitializeResult.self, from: Data("{}".utf8))
        #expect(minimal.protocolVersion == 1)
        #expect(minimal.agentCapabilities == nil)
        #expect(minimal.agentInfo == nil)

        let full = try JSONDecoder().decode(
            ACPInitializeResult.self,
            from: Data(
                #"{"protocolVersion":1,"agentCapabilities":{"loadSession":true},"agentInfo":{"name":"opencode","title":"OpenCode","version":"0.2.0"}}"#.utf8
            )
        )
        #expect(full.protocolVersion == 1)
        #expect(full.agentCapabilities?.loadSession == true)
        #expect(full.agentInfo == ACPAgentInfo(name: "opencode", title: "OpenCode", version: "0.2.0"))
    }

    // MARK: - Permission Policy & Resolver

    @Test
    func permissionPolicyAllowsOnlyExpectedToolKinds() {
        for kind in ["read", "search", "think", "edit", "delete", "move", "execute", "fetch", "other", nil] {
            #expect(ACPPermissionPolicy.denyAll.allows(toolKind: kind) == false)
            #expect(ACPPermissionPolicy.allowAll.allows(toolKind: kind) == true)
        }

        #expect(ACPPermissionPolicy.allowReadOnly.allows(toolKind: "read") == true)
        #expect(ACPPermissionPolicy.allowReadOnly.allows(toolKind: "SEARCH") == true)
        #expect(ACPPermissionPolicy.allowReadOnly.allows(toolKind: " think ") == true)

        for blocked in ["edit", "delete", "move", "execute", "fetch", "other", nil] {
            #expect(ACPPermissionPolicy.allowReadOnly.allows(toolKind: blocked) == false)
        }
    }

    @Test
    func permissionDecisionResolverHonorsPolicyPriorityAndFallbackAndEncodesWireJSON() throws {
        let fullOptions = [
            ACPPermissionOption(optionId: "allow-always", name: "Allow Always", kind: "allow_always"),
            ACPPermissionOption(optionId: "allow-once", name: "Allow Once", kind: "allow_once"),
            ACPPermissionOption(optionId: "reject-always", name: "Reject Always", kind: "reject_always"),
            ACPPermissionOption(optionId: "reject-once", name: "Reject Once", kind: "reject_once")
        ]

        let readRequest = ACPPermissionRequestParams(
            sessionId: "s1",
            toolCall: ACPPermissionToolCall(toolCallId: "tc1", title: "Read", kind: "read"),
            options: fullOptions
        )
        let editRequest = ACPPermissionRequestParams(
            sessionId: "s1",
            toolCall: ACPPermissionToolCall(toolCallId: "tc2", title: "Edit", kind: "edit"),
            options: fullOptions
        )

        #expect(ACPPermissionDecisionResolver.resolve(params: readRequest, policy: .denyAll) == .selected(optionId: "reject-once"))
        #expect(ACPPermissionDecisionResolver.resolve(params: readRequest, policy: .allowReadOnly) == .selected(optionId: "allow-once"))
        #expect(ACPPermissionDecisionResolver.resolve(params: editRequest, policy: .allowReadOnly) == .selected(optionId: "reject-once"))
        #expect(ACPPermissionDecisionResolver.resolve(params: editRequest, policy: .allowAll) == .selected(optionId: "allow-once"))

        let alwaysOnlyOptions = [
            ACPPermissionOption(optionId: "allow-always", kind: "allow_always"),
            ACPPermissionOption(optionId: "reject-always", kind: "reject_always")
        ]
        let alwaysRequest = ACPPermissionRequestParams(
            toolCall: ACPPermissionToolCall(kind: "execute"),
            options: alwaysOnlyOptions
        )
        #expect(ACPPermissionDecisionResolver.resolve(params: alwaysRequest, policy: .allowAll) == .selected(optionId: "allow-always"))
        #expect(ACPPermissionDecisionResolver.resolve(params: alwaysRequest, policy: .denyAll) == .selected(optionId: "reject-always"))

        let allowOnlyRequest = ACPPermissionRequestParams(
            toolCall: ACPPermissionToolCall(kind: "execute"),
            options: [ACPPermissionOption(optionId: "allow-once", kind: "allow_once")]
        )
        #expect(ACPPermissionDecisionResolver.resolve(params: allowOnlyRequest, policy: .denyAll) == .cancelled)

        let rejectOnlyRequest = ACPPermissionRequestParams(
            toolCall: ACPPermissionToolCall(kind: "read"),
            options: [ACPPermissionOption(optionId: "reject-once", kind: "reject_once")]
        )
        #expect(ACPPermissionDecisionResolver.resolve(params: rejectOnlyRequest, policy: .allowAll) == .cancelled)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let selectedJSON = try encoder.encode(ACPPermissionResponseResult(outcome: .selected(optionId: "opt-1")))
        #expect(
            String(decoding: selectedJSON, as: UTF8.self)
                == #"{"outcome":{"optionId":"opt-1","outcome":"selected"}}"#
        )

        let cancelledJSON = try encoder.encode(ACPPermissionResponseResult(outcome: .cancelled))
        #expect(
            String(decoding: cancelledJSON, as: UTF8.self)
                == #"{"outcome":{"outcome":"cancelled"}}"#
        )
    }

    // MARK: - Prompt Composer

    @Test
    func promptComposerWrapsTranscriptWhenInstructionsPresent() {
        let composed = ACPPromptComposer.buildPromptText(
            instructions: "  Fix grammar.  ",
            transcript: "  hello world  "
        )
        #expect(composed == "Fix grammar.\n\n<Transcript>\nhello world\n</Transcript>")

        let transcriptOnly = ACPPromptComposer.buildPromptText(
            instructions: "   \n ",
            transcript: "  Reply with OK.  "
        )
        #expect(transcriptOnly == "Reply with OK.")
    }

    // MARK: - ExternalProcessorEntry Codable & Helpers

    @Test
    func externalProcessorEntryDecodesLegacyJSONAndRoundTripsACPConfig() throws {
        let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let legacyJSON = """
        {
          "id": "\(id.uuidString)",
          "name": "Alma CLI",
          "kind": "almaCLI",
          "executablePath": "alma",
          "additionalArguments": [],
          "isEnabled": true
        }
        """

        let decodedLegacy = try JSONDecoder().decode(ExternalProcessorEntry.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.id == id)
        #expect(decodedLegacy.kind == .almaCLI)
        #expect(decodedLegacy.acpPermissionPolicy == .denyAll)
        #expect(decodedLegacy.acpWorkingDirectory == nil)

        let encodedLegacy = try JSONEncoder().encode(decodedLegacy)
        let encodedLegacyString = String(decoding: encodedLegacy, as: UTF8.self)
        #expect(!encodedLegacyString.contains("acpPermissionPolicy"))
        #expect(!encodedLegacyString.contains("acpWorkingDirectory"))

        let acpEntry = ExternalProcessorEntry(
            id: id,
            name: "OpenCode ACP",
            kind: .acp,
            executablePath: "opencode",
            additionalArguments: [ExternalProcessorArgument(value: "acp")],
            isEnabled: true,
            acpPermissionPolicy: .allowReadOnly,
            acpWorkingDirectory: "/Users/example/work"
        )

        let encodedACP = try JSONEncoder().encode(acpEntry)
        let encodedACPString = String(decoding: encodedACP, as: UTF8.self)
        #expect(encodedACPString.contains("\"acpPermissionPolicy\":\"allowReadOnly\""))
        #expect(encodedACPString.contains("\"acpWorkingDirectory\""))

        let decodedACP = try JSONDecoder().decode(ExternalProcessorEntry.self, from: encodedACP)
        #expect(decodedACP == acpEntry)
    }

    @Test
    func externalProcessorRunnerResolveExecutableURLFindsBareBinaryInSearchPaths() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let binaryURL = tempDir.appendingPathComponent("mock-acp")
        FileManager.default.createFile(
            atPath: binaryURL.path,
            contents: Data(),
            attributes: [.posixPermissions: 0o755]
        )

        let searchPaths = ExternalProcessorRunner.buildBareExecutableSearchPaths(
            environment: ["PATH": tempDir.path]
        )
        let resolved = ExternalProcessorRunner.resolveExecutableURL(
            for: "mock-acp",
            searchPaths: searchPaths
        )
        #expect(resolved?.path == binaryURL.path)
        #expect(ExternalProcessorRunner.resolveExecutableURL(for: "   ", searchPaths: searchPaths) == nil)
        #expect(ExternalProcessorRunner.resolveExecutableURL(for: "nonexistent-acp-bin-xyz", searchPaths: searchPaths) == nil)
    }

    @Test
    func externalProcessorRefiningDefaultProgressForwardsToBaseRefine() async throws {
        let refiner = LegacyExternalProcessorRefinerStub()
        let entry = ExternalProcessorEntry(name: "Test", kind: .acp, executablePath: "opencode")

        let output = try await refiner.refine(
            text: "raw",
            prompt: "clean",
            processor: entry,
            onProgress: { _ in }
        )
        #expect(output == "clean:raw")
    }
}

private struct LegacyExternalProcessorRefinerStub: ExternalProcessorRefining {
    func refine(
        text: String,
        prompt: String,
        processor _: ExternalProcessorEntry
    ) async throws -> String {
        "\(prompt):\(text)"
    }
}
