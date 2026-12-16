import Foundation
import os
import Testing
@testable import VoicePi

struct ACPSessionModelTests {
    @Test
    func sessionNewResultDecodesUngroupedAndGroupedModelConfigOptions() throws {
        let ungroupedJSON = #"""
        {
          "sessionId": "s-1",
          "configOptions": [
            {
              "id": "mode",
              "name": "Mode",
              "category": "mode",
              "type": "select",
              "currentValue": "code",
              "options": [{"value": "code", "name": "Code"}]
            },
            {
              "id": "llm_model",
              "name": "Model",
              "category": "model",
              "type": "select",
              "currentValue": "gpt-5",
              "options": [
                {"value": "gpt-5", "name": "GPT-5"},
                {"value": "claude-sonnet-4", "name": "Claude Sonnet 4"}
              ]
            }
          ]
        }
        """#

        let ungrouped = try JSONDecoder().decode(ACPSessionNewResult.self, from: Data(ungroupedJSON.utf8))
        let ungroupedModel = try #require(ACPSessionModelSelector.modelOption(in: ungrouped.configOptions))
        #expect(ungroupedModel.id == "llm_model")
        #expect(ungroupedModel.currentValue == "gpt-5")
        #expect(ungroupedModel.availableValues == ["gpt-5", "claude-sonnet-4"])

        let groupedJSON = #"""
        {
          "sessionId": "s-2",
          "configOptions": [
            {
              "id": "model",
              "name": "Model",
              "type": "select",
              "currentValue": "fast-1",
              "options": [
                {
                  "group": "Fast",
                  "options": [
                    {"value": "fast-1", "name": "Fast 1"},
                    {"value": "fast-2", "name": "Fast 2"}
                  ]
                },
                {
                  "group": "Reasoning",
                  "options": [
                    {"value": "deep-1", "name": "Deep 1"}
                  ]
                }
              ]
            }
          ]
        }
        """#

        let grouped = try JSONDecoder().decode(ACPSessionNewResult.self, from: Data(groupedJSON.utf8))
        let groupedModel = try #require(ACPSessionModelSelector.modelOption(in: grouped.configOptions))
        #expect(groupedModel.id == "model")
        #expect(groupedModel.currentValue == "fast-1")
        #expect(groupedModel.availableValues == ["fast-1", "fast-2", "deep-1"])
    }

    @Test
    func externalProcessorEntryPersistsOptionalACPModelAndOmitsBlankValues() throws {
        let id = UUID(uuidString: "22222222-3333-4444-5555-666666666666")!
        let blankModelEntry = ExternalProcessorEntry(
            id: id,
            name: "OpenCode",
            kind: .acp,
            executablePath: "opencode",
            additionalArguments: [ExternalProcessorArgument(value: "acp")],
            acpModel: "   "
        )
        let encodedBlank = try JSONEncoder().encode(blankModelEntry)
        let encodedBlankText = String(decoding: encodedBlank, as: UTF8.self)
        #expect(!encodedBlankText.contains("acpModel"))

        let decodedBlank = try JSONDecoder().decode(ExternalProcessorEntry.self, from: encodedBlank)
        #expect(decodedBlank.acpModel == nil)

        let modelEntry = ExternalProcessorEntry(
            id: id,
            name: "Claude Code",
            kind: .acp,
            executablePath: "claude-code-acp",
            acpModel: "claude-sonnet-4"
        )
        let encodedModel = try JSONEncoder().encode(modelEntry)
        let decodedModel = try JSONDecoder().decode(ExternalProcessorEntry.self, from: encodedModel)
        #expect(decodedModel.acpModel == "claude-sonnet-4")
    }

    @Test
    func clientSetsRequestedModelViaSetConfigOptionBeforePromptAndSkipsWhenAlreadyActive() async throws {
        let recordedMethods = OSAllocatedUnfairLock<[String]>(initialState: [])
        let setConfigPayloads = OSAllocatedUnfairLock<[[String: Any]]>(initialState: [])

        let transport = ModelMockACPTransport { transport, message in
            guard let method = message["method"] as? String else { return }
            recordedMethods.withLock { $0.append(method) }

            switch method {
            case "initialize":
                transport.enqueueRPCResult(id: message["id"] ?? 1, result: ["protocolVersion": 1])
            case "session/new":
                transport.enqueueRPCResult(
                    id: message["id"] ?? 2,
                    result: [
                        "sessionId": "sess-model",
                        "configOptions": [
                            [
                                "id": "llm_model",
                                "category": "model",
                                "type": "select",
                                "currentValue": "gpt-5-mini",
                                "options": [
                                    ["value": "gpt-5-mini", "name": "GPT-5 Mini"],
                                    ["value": "gpt-5", "name": "GPT-5"]
                                ]
                            ]
                        ]
                    ]
                )
            case "session/set_config_option":
                let params = message["params"] as? [String: Any] ?? [:]
                setConfigPayloads.withLock { $0.append(params) }
                let selectedValue = params["value"] as? String ?? ""
                transport.enqueueRPCResult(
                    id: message["id"] ?? 3,
                    result: [
                        "configOptions": [
                            [
                                "id": "llm_model",
                                "category": "model",
                                "type": "select",
                                "currentValue": selectedValue,
                                "options": [
                                    ["value": "gpt-5-mini", "name": "GPT-5 Mini"],
                                    ["value": "gpt-5", "name": "GPT-5"]
                                ]
                            ]
                        ]
                    ]
                )
            case "session/prompt":
                transport.enqueueSessionUpdate(
                    sessionID: "sess-model",
                    update: ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "Refined"]]
                )
                transport.enqueueRPCResult(id: message["id"] ?? 4, result: ["stopReason": "end_turn"])
            default:
                break
            }
        }

        let client = ACPClient(transport: transport)
        _ = try await client.connect(timeout: .seconds(5))

        // First prompt requests a different model -> must invoke session/set_config_option before session/prompt.
        let firstOutput = try await client.runPrompt(
            cwd: "/tmp",
            promptText: "First",
            permissionPolicy: .denyAll,
            model: "gpt-5",
            timeout: .seconds(5)
        )
        #expect(firstOutput == "Refined")
        #expect(recordedMethods.withLock { $0 } == [
            "initialize",
            "session/new",
            "session/set_config_option",
            "session/prompt"
        ])
        let payloads = setConfigPayloads.withLock { $0 }
        #expect(payloads.count == 1)
        #expect((payloads[0]["sessionId"] as? String) == "sess-model")
        #expect((payloads[0]["configId"] as? String) == "llm_model")
        #expect((payloads[0]["value"] as? String) == "gpt-5")

        // Second prompt requests the model already active as currentValue -> must skip set_config_option.
        recordedMethods.withLock { $0.removeAll() }
        let secondOutput = try await client.runPrompt(
            cwd: "/tmp",
            promptText: "Second",
            permissionPolicy: .denyAll,
            model: "gpt-5-mini",
            timeout: .seconds(5)
        )
        #expect(secondOutput == "Refined")
        #expect(recordedMethods.withLock { $0 } == [
            "session/new",
            "session/prompt"
        ])
        #expect(setConfigPayloads.withLock { $0.count } == 1)

        await client.close()
    }

    @Test
    func clientRejectsUnadvertisedUnknownOrUnconfirmedModelBeforePrompting() async throws {
        // 1. No model selector advertised
        let noSelectorTransport = ModelMockACPTransport { transport, message in
            guard let method = message["method"] as? String else { return }
            switch method {
            case "initialize":
                transport.enqueueRPCResult(id: message["id"] ?? 1, result: ["protocolVersion": 1])
            case "session/new":
                transport.enqueueRPCResult(id: message["id"] ?? 2, result: ["sessionId": "s-none"])
            default:
                Issue.record("Should not call \(method) when model selector is missing")
            }
        }
        let noSelectorClient = ACPClient(transport: noSelectorTransport)
        _ = try await noSelectorClient.connect(timeout: .seconds(5))
        await #expect {
            _ = try await noSelectorClient.runPrompt(
                cwd: "/tmp",
                promptText: "Hi",
                permissionPolicy: .denyAll,
                model: "gpt-5",
                timeout: .seconds(5)
            )
        } throws: { error in
            if case ACPWireError.protocolViolation = error { return true }
            return false
        }
        await noSelectorClient.close()

        // 2. Requested model not in options list
        let unknownModelTransport = ModelMockACPTransport { transport, message in
            guard let method = message["method"] as? String else { return }
            switch method {
            case "initialize":
                transport.enqueueRPCResult(id: message["id"] ?? 1, result: ["protocolVersion": 1])
            case "session/new":
                transport.enqueueRPCResult(
                    id: message["id"] ?? 2,
                    result: [
                        "sessionId": "s-unknown",
                        "configOptions": [
                            [
                                "id": "model",
                                "category": "model",
                                "type": "select",
                                "currentValue": "gpt-5-mini",
                                "options": [["value": "gpt-5-mini", "name": "GPT-5 Mini"]]
                            ]
                        ]
                    ]
                )
            default:
                Issue.record("Should not call \(method) when model is unavailable")
            }
        }
        let unknownModelClient = ACPClient(transport: unknownModelTransport)
        _ = try await unknownModelClient.connect(timeout: .seconds(5))
        await #expect {
            _ = try await unknownModelClient.runPrompt(
                cwd: "/tmp",
                promptText: "Hi",
                permissionPolicy: .denyAll,
                model: "nonexistent-model",
                timeout: .seconds(5)
            )
        } throws: { error in
            if case ACPWireError.protocolViolation = error { return true }
            return false
        }
        await unknownModelClient.close()

        // 3. Agent does not confirm requested model in set_config_option response
        let unconfirmedTransport = ModelMockACPTransport { transport, message in
            guard let method = message["method"] as? String else { return }
            switch method {
            case "initialize":
                transport.enqueueRPCResult(id: message["id"] ?? 1, result: ["protocolVersion": 1])
            case "session/new":
                transport.enqueueRPCResult(
                    id: message["id"] ?? 2,
                    result: [
                        "sessionId": "s-unconfirmed",
                        "configOptions": [
                            [
                                "id": "model",
                                "category": "model",
                                "type": "select",
                                "currentValue": "gpt-5-mini",
                                "options": [
                                    ["value": "gpt-5-mini", "name": "GPT-5 Mini"],
                                    ["value": "gpt-5", "name": "GPT-5"]
                                ]
                            ]
                        ]
                    ]
                )
            case "session/set_config_option":
                transport.enqueueRPCResult(
                    id: message["id"] ?? 3,
                    result: [
                        "configOptions": [
                            [
                                "id": "model",
                                "category": "model",
                                "type": "select",
                                "currentValue": "gpt-5-mini",
                                "options": [
                                    ["value": "gpt-5-mini", "name": "GPT-5 Mini"],
                                    ["value": "gpt-5", "name": "GPT-5"]
                                ]
                            ]
                        ]
                    ]
                )
            default:
                Issue.record("Should not call \(method) when model selection is unconfirmed")
            }
        }
        let unconfirmedClient = ACPClient(transport: unconfirmedTransport)
        _ = try await unconfirmedClient.connect(timeout: .seconds(5))
        await #expect {
            _ = try await unconfirmedClient.runPrompt(
                cwd: "/tmp",
                promptText: "Hi",
                permissionPolicy: .denyAll,
                model: "gpt-5",
                timeout: .seconds(5)
            )
        } throws: { error in
            if case ACPWireError.protocolViolation = error { return true }
            return false
        }
        await unconfirmedClient.close()
    }

    @Test
    func refinerForwardsConfiguredACPModelToSessionSetConfigOption() async throws {
        let selectedModels = OSAllocatedUnfairLock<[String]>(initialState: [])

        let pool = ACPConnectionPool(
            transportFactory: { _ in
                ModelMockACPTransport { transport, message in
                    guard let method = message["method"] as? String else { return }
                    switch method {
                    case "initialize":
                        transport.enqueueRPCResult(id: message["id"] ?? 1, result: ["protocolVersion": 1])
                    case "session/new":
                        transport.enqueueRPCResult(
                            id: message["id"] ?? 2,
                            result: [
                                "sessionId": "s-refiner",
                                "configOptions": [
                                    [
                                        "id": "model",
                                        "category": "model",
                                        "type": "select",
                                        "currentValue": "default-model",
                                        "options": [
                                            ["value": "default-model", "name": "Default"],
                                            ["value": "fast-model", "name": "Fast"]
                                        ]
                                    ]
                                ]
                            ]
                        )
                    case "session/set_config_option":
                        let value = (message["params"] as? [String: Any])?["value"] as? String ?? ""
                        selectedModels.withLock { $0.append(value) }
                        transport.enqueueRPCResult(
                            id: message["id"] ?? 3,
                            result: [
                                "configOptions": [
                                    [
                                        "id": "model",
                                        "category": "model",
                                        "type": "select",
                                        "currentValue": value,
                                        "options": [
                                            ["value": "default-model", "name": "Default"],
                                            ["value": "fast-model", "name": "Fast"]
                                        ]
                                    ]
                                ]
                            ]
                        )
                    case "session/prompt":
                        transport.enqueueSessionUpdate(
                            sessionID: "s-refiner",
                            update: ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "OK"]]
                        )
                        transport.enqueueRPCResult(id: message["id"] ?? 4, result: ["stopReason": "end_turn"])
                    default:
                        break
                    }
                }
            }
        )

        let refiner = AppControllerExternalProcessorRefiner(acpPool: pool)
        let entry = ExternalProcessorEntry(
            name: "Fast ACP",
            kind: .acp,
            executablePath: "mock-acp",
            acpModel: "fast-model"
        )

        let output = try await refiner.refine(text: "hello", prompt: "clean", processor: entry)
        #expect(output == "OK")
        #expect(selectedModels.withLock { $0 } == ["fast-model"])

        let testOutput = try await refiner.testProcessor(entry)
        #expect(testOutput == "OK")
        #expect(selectedModels.withLock { $0 } == ["fast-model", "fast-model"])

        await refiner.shutdown()
    }
}

private final class ModelMockACPTransport: ACPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (ModelMockACPTransport, [String: Any]) throws -> Void

    private let onMessage: Handler
    private let alive = OSAllocatedUnfairLock<Bool>(initialState: false)
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    let incomingLines: AsyncThrowingStream<Data, Error>

    init(onMessage: @escaping Handler) {
        self.onMessage = onMessage
        var streamContinuation: AsyncThrowingStream<Data, Error>.Continuation!
        self.incomingLines = AsyncThrowingStream { streamContinuation = $0 }
        self.continuation = streamContinuation
    }

    func start() async throws {
        alive.withLock { $0 = true }
    }

    func send(_ lineData: Data) async throws {
        let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any] ?? [:]
        try onMessage(self, obj)
    }

    func stderrSnapshot() async -> String { "" }
    func isAlive() async -> Bool { alive.withLock { $0 } }

    func terminate() async {
        alive.withLock { $0 = false }
        continuation.finish()
    }

    func terminateSynchronously() {
        alive.withLock { $0 = false }
        continuation.finish()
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

    private func enqueueIncomingObject(_ object: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: []) {
            continuation.yield(data)
        }
    }
}
