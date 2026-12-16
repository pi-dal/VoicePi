import Foundation

// MARK: - Remote ASR Streaming Client Protocol

/// Protocol for provider-specific realtime ASR streaming clients.
/// Modeled on macOS Sources/VoicePi/Adapters/ASR/RemoteASRStreamingClient.swift,
/// but with iOS-native signatures: ASRConfig replaces RemoteASRConfiguration,
/// ASRProvider replaces ASRBackend, SupportedLanguage is dropped.
///
/// Language assumption (documented per Cindy's P2a gate requirement):
/// iOS hardcodes zh-CN (Simplified Chinese) at the protocol level for Aliyun/Volcengine.
/// macOS passes SupportedLanguage through connect() but both Aliyun and Volcengine
/// clients already ignore the parameter (`_ = language`). macOS routes language
/// via model-side configuration, not the connect call. iOS follows the same approach
/// — language is encoded in the ASR request payload / start message, not in connect().
/// Behaviorally equivalent to macOS; the parameter was dead weight.

// MARK: - Events

enum RemoteASRStreamEvent: Equatable {
    case partial(text: String)
    case final(text: String)
    case timeout(kind: String)
    case closedByServer(code: URLSessionWebSocketTask.CloseCode, reason: String?)
    case protocolError(message: String)
}

// MARK: - Errors

enum RemoteASRStreamingError: LocalizedError, Equatable {
    case connectFailed(String)
    case authenticationFailed
    case protocolError(String)
    case streamSendFailed(String)
    case finalTimeout
    case serverClosed(String?)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .connectFailed(let message):
            return message.isEmpty ? "Failed to connect realtime ASR." : message
        case .authenticationFailed:
            return "Realtime ASR authentication failed."
        case .protocolError(let message):
            return message.isEmpty ? "Realtime ASR protocol error." : message
        case .streamSendFailed(let message):
            return message.isEmpty ? "Failed to stream audio to realtime ASR." : message
        case .finalTimeout:
            return "Realtime ASR final timeout."
        case .serverClosed(let reason):
            if let reason, !reason.isEmpty {
                return "Realtime ASR server closed connection: \(reason)"
            }
            return "Realtime ASR server closed the connection."
        case .cancelled:
            return "Realtime ASR session cancelled."
        }
    }
}

// MARK: - Client Protocol

protocol RemoteASRStreamingClient: AnyObject {
    var events: AsyncStream<RemoteASRStreamEvent> { get }

    /// Connect to the realtime ASR endpoint using the given config.
    /// Provider type is self-evident from the concrete client class.
    func connect(config: ASRConfig) async throws

    /// Send a raw 16-bit little-endian PCM audio frame.
    func sendPCM16LEFrame(_ frame: Data) async throws

    /// Signal end of audio input.
    func finishInput() async throws

    /// Await the final transcription result with a timeout.
    func awaitFinalResult(timeoutSeconds: Double) async throws -> String

    /// Close the connection.
    func close() async
}
