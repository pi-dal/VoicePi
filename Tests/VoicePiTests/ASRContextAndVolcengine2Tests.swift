import Foundation
import Testing
import VoicePiCore
@testable import VoicePi

struct ASRContextAndVolcengine2Tests {
    // MARK: - ASRContextCapture pure helpers

    @Test
    func focusedContextExtractsBeforeSelectionAndAfterWithinCharacterCaps() {
        let prefix = String(repeating: "a", count: 350)
        let selected = "VoicePiCore"
        let suffix = String(repeating: "b", count: 150)
        let fullText = prefix + selected + suffix

        let items = ASRContextCapture.extractFocusedContext(
            value: fullText,
            selectedRange: NSRange(location: 350, length: selected.count)
        )

        #expect(items.count == 3)
        #expect(items[0].count == 300)
        #expect(items[0] == String(repeating: "a", count: 300))
        #expect(items[1] == "VoicePiCore")
        #expect(items[2].count == 100)
        #expect(items[2] == String(repeating: "b", count: 100))
    }

    @Test
    func focusedContextFallsBackToTrailingTextWithoutSelectionRange() {
        let fullText = String(repeating: "x", count: 400)
        let items = ASRContextCapture.extractFocusedContext(value: fullText, selectedRange: nil)

        #expect(items == [String(repeating: "x", count: 300)])
    }

    @Test
    func secureFieldCheckMatchesBothSubroleAndRole() {
        #expect(ASRContextCapture.isSecureElement(role: "AXTextField", subrole: "AXSecureTextField"))
        #expect(ASRContextCapture.isSecureElement(role: "AXSecureTextField", subrole: nil))
        #expect(ASRContextCapture.isSecureElement(role: "AXTextArea", subrole: nil) == false)
    }

    @Test
    func electronDetectionChecksBundledFrameworkPath() {
        let appURL = URL(fileURLWithPath: "/Applications/Cursor.app", isDirectory: true)
        #expect(
            ASRContextCapture.isElectronBundle(at: appURL) { path in
                path == "/Applications/Cursor.app/Contents/Frameworks/Electron Framework.framework"
            }
        )
        #expect(
            ASRContextCapture.isElectronBundle(at: appURL) { _ in false } == false
        )
    }

    @Test
    func timeBudgetHelperReturnsNilWithoutWaitingForSlowOperation() async {
        let gate = SlowOperationGate()
        defer { gate.release() }

        let result: String? = await ASRContextCapture.firstResult(within: 0.03) {
            await gate.wait()
            return "too-late"
        }

        #expect(result == nil)
        #expect(gate.didFinishWaiting == false)
    }

    // MARK: - Volcengine 2.0 Protocol Upgrades

    @Test
    func volcengineProtocolDecompressesGzipServerFrames() throws {
        let json = try JSONSerialization.data(
            withJSONObject: ["result": ["text": "压缩帧解析成功"], "is_final": true],
            options: []
        )
        let compressed = try GzipCodec.compress(json)

        var frame = Data([0x11, 0x92, 0x11, 0x00]) // fullServerResponse, negativeSequenceFlag, json, gzip
        var seq = Int32(-4).bigEndian
        withUnsafeBytes(of: &seq) { frame.append(contentsOf: $0) }
        var len = UInt32(compressed.count).bigEndian
        withUnsafeBytes(of: &len) { frame.append(contentsOf: $0) }
        frame.append(compressed)

        let event = try VolcengineRealtimeProtocol.parseServerMessage(frame)
        #expect(event == .final(text: "压缩帧解析成功"))
    }

    @Test
    func volcengineStartFrameIncludesStructuredCorpusContextAndSecondPassFlags() throws {
        let configuration = RemoteASRConfiguration(
            baseURL: "https://openspeech.bytedance.com",
            apiKey: "ak-test",
            model: "bigmodel",
            prompt: "custom note",
            volcengineAppID: "app-test"
        )
        let captureContext = ASRCaptureContext(
            hotwords: ["VoicePi", "TinyKoe"],
            texts: ["正在编辑 Swift 文件", "Cursor — AppController.swift"]
        )

        let frame = try VolcengineRealtimeProtocol.makeStartFrame(
            configuration: configuration,
            requestID: "req-ctx",
            captureContext: captureContext
        )
        let payloadLength = frame.withUnsafeBytes { raw -> Int in
            let b = raw.bindMemory(to: UInt8.self)
            return Int(UInt32(b[4]) << 24 | UInt32(b[5]) << 16 | UInt32(b[6]) << 8 | UInt32(b[7]))
        }
        let payload = Data(frame[8..<(8 + payloadLength)])
        let object = try #require(
            try JSONSerialization.jsonObject(with: payload) as? [String: Any]
        )
        let request = try #require(object["request"] as? [String: Any])
        #expect(request["enable_ddc"] as? Bool == true)
        #expect(request["enable_nonstream"] as? Bool == true)
        #expect(request["result_type"] as? String == "full")
        #expect(request["show_utterances"] as? Bool == true)

        let corpus = try #require(request["corpus"] as? [String: Any])
        let corpusContextString = try #require(corpus["context"] as? String)
        let corpusContext = try #require(
            try JSONSerialization.jsonObject(with: Data(corpusContextString.utf8)) as? [String: Any]
        )
        let hotwords = try #require(corpusContext["hotwords"] as? [[String: String]])
        #expect(hotwords.map { $0["word"] } == ["VoicePi", "TinyKoe"])
        #expect(corpusContext["context_type"] as? String == "dialog_ctx")
        let contextData = try #require(corpusContext["context_data"] as? [[String: String]])
        #expect(contextData.map { $0["text"] } == ["正在编辑 Swift 文件", "Cursor — AppController.swift"])
    }

    @Test
    func volcengineSupportsSingleAPIKeyAgentPlanAndPayAsYouGoModes() throws {
        let agentPlanConfig = RemoteASRConfiguration(
            baseURL: "https://openspeech.bytedance.com",
            apiKey: "ark-secret-123",
            model: "bigmodel",
            prompt: "",
            volcengineAppID: ""
        )
        #expect(agentPlanConfig.isConfigured(for: .remoteVolcengineASR))
        let agentURL = try VolcengineRealtimeProtocol.normalizeWebSocketEndpoint(
            from: agentPlanConfig.baseURL,
            configuration: agentPlanConfig
        )
        #expect(agentURL.absoluteString == "wss://openspeech.bytedance.com/api/v3/plan/sauc/bigmodel_async")

        let agentHeaders = try VolcengineRealtimeProtocol.makeHandshakeHeaders(
            configuration: agentPlanConfig,
            requestID: "req-ark"
        )
        #expect(agentHeaders["X-Api-Key"] == "ark-secret-123")
        #expect(agentHeaders["X-Api-Resource-Id"] == "volc.seedasr.sauc.duration")
        #expect(agentHeaders["X-Api-Sequence"] == "-1")
        #expect(agentHeaders["X-Api-App-Key"] == nil)

        let paygConfig = RemoteASRConfiguration(
            baseURL: "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async",
            apiKey: "console-v2-key",
            model: "volc.seedasr.sauc.duration",
            prompt: "",
            volcengineAppID: ""
        )
        #expect(paygConfig.isConfigured(for: .remoteVolcengineASR))
        let paygURL = try VolcengineRealtimeProtocol.normalizeWebSocketEndpoint(
            from: paygConfig.baseURL,
            configuration: paygConfig
        )
        #expect(paygURL.absoluteString == "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async")
        let paygHeaders = try VolcengineRealtimeProtocol.makeHandshakeHeaders(
            configuration: paygConfig,
            requestID: "req-payg"
        )
        #expect(paygHeaders["X-Api-Key"] == "console-v2-key")
        #expect(paygHeaders["X-Api-Resource-Id"] == "volc.seedasr.sauc.duration")
    }

    // MARK: - OpenAI-compatible prompt enrichment

    @Test
    func remoteASRConfigurationMergesCaptureContextIntoEffectivePrompt() {
        let config = RemoteASRConfiguration(prompt: "Prefer concise punctuation.")
        let context = ASRCaptureContext(
            hotwords: ["VoicePi", "CoreAudio"],
            texts: ["before cursor text", "Xcode — SpeechRecorder.swift"]
        )

        let merged = config.effectivePrompt(for: .remoteOpenAICompatible, captureContext: context)
        #expect(merged.contains("Prefer concise punctuation."))
        #expect(merged.contains("VoicePi"))
        #expect(merged.contains("CoreAudio"))
        #expect(merged.contains("Xcode — SpeechRecorder.swift"))
        #expect(merged.contains("before cursor text"))
    }
}

private final class SlowOperationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var isReleased = false
    private var finished = false

    var didFinishWaiting: Bool {
        lock.withLock { finished }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let shouldResumeImmediately = lock.withLock { () -> Bool in
                if isReleased {
                    return true
                }
                self.continuation = continuation
                return false
            }
            if shouldResumeImmediately {
                continuation.resume()
            }
        }
        lock.withLock { finished = true }
    }

    func release() {
        let active = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            isReleased = true
            let current = continuation
            continuation = nil
            return current
        }
        active?.resume()
    }
}
