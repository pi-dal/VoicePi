import Foundation

// MARK: - Realtime ASR Streaming Error Mapper

/// Maps low-level transport errors to RemoteASRStreamingError.
/// Ported from macOS Sources/VoicePi/Adapters/ASR/RealtimeASRStreamingErrorMapper.swift.
enum RealtimeASRStreamingErrorMapper {
    static func mapConnectError(_ error: Error) -> RemoteASRStreamingError {
        if let streamingError = error as? RemoteASRStreamingError {
            return streamingError
        }

        let urlError = error as? URLError
        switch urlError?.code {
        case .cancelled:
            return .cancelled
        case .userAuthenticationRequired:
            return .authenticationFailed
        default:
            break
        }

        let nsError = error as NSError
        if nsError.code == 401 || nsError.code == 403 {
            return .authenticationFailed
        }

        let lowered = error.localizedDescription.lowercased()
        if lowered.contains("401") || lowered.contains("403")
            || lowered.contains("unauthorized") || lowered.contains("forbidden") {
            return .authenticationFailed
        }

        return .connectFailed(error.localizedDescription)
    }
}
