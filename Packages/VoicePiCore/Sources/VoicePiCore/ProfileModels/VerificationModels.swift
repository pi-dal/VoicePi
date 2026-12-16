import Foundation

// MARK: - Verification State

/// Headless verification state model — no UI presentation.
/// UI mapping (icons, colors, text) lives in the app layer.
public enum VerificationState: Equatable, Sendable {
    case unverified
    case verifying
    case verified
    case configured
    case failed(VerificationError)

    public var isVerified: Bool {
        if case .verified = self { return true }
        return false
    }

    public var isConfigured: Bool {
        if case .configured = self { return true }
        return false
    }

    public var isVerifying: Bool {
        if case .verifying = self { return true }
        return false
    }
}

// MARK: - Verification Error

/// Minimal error classification for API key verification.
/// Covers the four main categories Cindy requested;
/// taxonomy kept small for B1, expandable in B2.
public enum VerificationError: Error, Equatable, Sendable {
    case missingKey
    case network(String)
    case unauthorized(code: Int)
    case unknown(String)
}

extension VerificationError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingKey:
            return "API key is empty."
        case .network(let detail):
            return "Network error: \(detail)"
        case .unauthorized(let code):
            switch code {
            case 401:
                return "Invalid API key. Check your key and try again."
            case 403:
                return "Access denied. Your key may not have permission for this endpoint."
            default:
                return "Authorization failed (HTTP \(code))."
            }
        case .unknown(let detail):
            return "Verification failed: \(detail)"
        }
    }
}
