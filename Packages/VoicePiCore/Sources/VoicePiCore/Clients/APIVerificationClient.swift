import Foundation

// MARK: - API Verification Client

/// Headless probe client for API key verification.
/// Sends a lightweight HEAD request to `{baseURL}/v1/models`
/// to validate: network reachability, API key validity, endpoint existence.
///
/// Does NOT contain UI presentation logic — that lives in the app layer.
public final class APIVerificationClient: Sendable {

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - ASR Probe

    /// Probe the ASR API endpoint to verify the key is valid.
    /// Dispatches to provider-specific verification based on `config.provider`.
    /// - `.openAICompatible`: HEAD `{config.baseURL}/v1/models` (user-entered baseURL)
    /// - `.aliyun`: HEAD `https://dashscope.aliyuncs.com/compatible-mode/v1/models` (fixed endpoint)
    /// - `.volcengine`: local validation via `ASRConfig.isConfigured(for: .volcengine)`
    public func probeASR(config: ASRConfig) async -> Result<Void, VerificationError> {
        switch config.provider {
        case .openAICompatible:
            return await probeOpenAICompatible(config: config)
        case .aliyun:
            return await probeAliyun(config: config)
        case .volcengine:
            return await validateVolcengine(config: config)
        }
    }

    // MARK: - OpenAI-Compatible Probe (existing behavior)

    private func probeOpenAICompatible(config: ASRConfig) async -> Result<Void, VerificationError> {
        guard !config.apiKey.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .failure(.missingKey)
        }

        guard let url = RefinementStream.modelsEndpoint(baseURL: config.baseURL) else {
            return .failure(.network("Invalid base URL"))
        }

        return await probe(url: url, apiKey: config.apiKey)
    }

    // MARK: - Aliyun Probe

    /// Probe Aliyun DashScope with a fixed endpoint.
    /// Uses the same `Authorization: bearer {apiKey}` header as
    /// `AliyunRealtimeProtocol.makeHandshakeHeaders(apiKey:workspace:)`
    /// — a successful response proves the API key is valid for DashScope
    /// WebSocket connections.
    private func probeAliyun(config: ASRConfig) async -> Result<Void, VerificationError> {
        guard !config.apiKey.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .failure(.missingKey)
        }

        guard let url = URL(string: "https://dashscope.aliyuncs.com/compatible-mode/v1/models") else {
            return .failure(.network("Invalid DashScope endpoint"))
        }

        return await probe(url: url, apiKey: config.apiKey)
    }

    // MARK: - Volcengine Validation

    /// Volcengine BigModel uses HMAC-SHA256 request signing — not Bearer auth.
    /// A lightweight HTTP HEAD probe is not meaningful here.
    /// Instead, validate all runtime-required fields using the same
    /// `ASRConfig.isConfigured(for: .volcengine)` gate the P2b runtime uses
    /// in `VolcengineRealtimeASRClient.connect(config:)`.
    private func validateVolcengine(config: ASRConfig) async -> Result<Void, VerificationError> {
        guard config.isConfigured(for: .volcengine) else {
            // Map missing fields to specific errors for UI feedback
            let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespaces)
            let trimmedAppID = config.volcengineAppID.trimmingCharacters(in: .whitespaces)
            let trimmedBaseURL = config.baseURL.trimmingCharacters(in: .whitespaces)
            let trimmedModel = config.model.trimmingCharacters(in: .whitespaces)

            if trimmedKey.isEmpty && trimmedAppID.isEmpty {
                return .failure(.missingKey)
            }
            if trimmedKey.isEmpty {
                return .failure(.missingKey)
            }
            if trimmedAppID.isEmpty {
                return .failure(.missingKey)
            }
            // baseURL or model empty — shouldn't happen with fixed-endpoint UI,
            // but gate honestly via isConfigured
            if trimmedBaseURL.isEmpty || trimmedModel.isEmpty {
                return .failure(.network("ASR configuration incomplete — missing base URL or model"))
            }
            return .failure(.unknown("ASR configuration incomplete"))
        }
        return .success(())
    }

    // MARK: - Refinement Probe

    /// Probe the Refinement API endpoint to verify the key is valid.
    public func probeRefinement(config: RefinementConfig) async -> Result<Void, VerificationError> {
        guard !config.apiKey.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .failure(.missingKey)
        }

        guard let url = RefinementStream.modelsEndpoint(baseURL: config.baseURL) else {
            return .failure(.network("Invalid base URL"))
        }

        return await probe(url: url, apiKey: config.apiKey)
    }

    // MARK: - Probe Implementation

    private func probe(url: URL, apiKey: String) async -> Result<Void, VerificationError> {
        let headResult = await executeProbe(url: url, apiKey: apiKey, method: "HEAD")
        if case .failure(.unknown(let msg)) = headResult, msg.contains("HTTP 405") {
            return await executeProbe(url: url, apiKey: apiKey, method: "GET")
        }
        return headResult
    }

    private func executeProbe(url: URL, apiKey: String, method: String) async -> Result<Void, VerificationError> {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10

        do {
            let (_, response) = try await session.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                return .failure(.unknown("Invalid response type"))
            }

            switch httpResponse.statusCode {
            case 200...299:
                return .success(())
            case 401, 403:
                return .failure(.unauthorized(code: httpResponse.statusCode))
            case 404:
                return .failure(.network("API endpoint not found. Check the base URL."))
            default:
                return .failure(.unknown("Unexpected response (HTTP \(httpResponse.statusCode))"))
            }
        } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut:
                return .failure(.network("No internet connection or request timed out."))
            case .cannotFindHost, .cannotConnectToHost:
                return .failure(.network("Cannot reach \(error.failingURL?.host ?? "server")."))
            default:
                return .failure(.network(error.localizedDescription))
            }
        } catch {
            return .failure(.unknown(error.localizedDescription))
        }
    }
}
