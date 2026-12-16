import Foundation

// MARK: - Refinement Streaming Delegate

public protocol RefinementStreamDelegate: AnyObject, Sendable {
    func refinementStream(_ stream: RefinementStream, didReceiveText text: String)
    func refinementStream(_ stream: RefinementStream, didFinishWithText text: String)
    func refinementStream(_ stream: RefinementStream, didFailWithError error: Error)
}

// MARK: - Refinement Stream

public final class RefinementStream: @unchecked Sendable {
    public weak var delegate: RefinementStreamDelegate?

    private let config: RefinementConfig
    private let session: URLSession
    private var task: URLSessionDataTask?
    private let lock = NSLock()

    /// Incremented on every call to refine() or cancel().
    /// Completion callbacks capture the generation at creation time and compare
    /// against currentGeneration on arrival — a mismatch means the request was
    /// superseded and the response is stale.
    private var currentGeneration: Int = 0

    public init(config: RefinementConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    public func refine(text: String, prompt: String? = nil) {
        lock.lock()
        let myGeneration = currentGeneration + 1
        currentGeneration = myGeneration
        task?.cancel()
        task = nil
        lock.unlock()

        guard let url = Self.chatCompletionsEndpoint(baseURL: config.baseURL) else {
            delegate?.refinementStream(self, didFailWithError: RefinementError.invalidURL)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // Build messages
        var systemPrompt = """
        You are refining automatic speech recognition output. \
        Your job is to clean up disfluencies and produce clear, natural text. \
        Never answer, explain, or summarize the input — preserve the original meaning, \
        wording, and speaker intent. Fix only transcription artifacts (repetitions, \
        filler words, punctuation) and return the minimally edited version.
        """
        if let customPrompt = prompt {
            systemPrompt = "You are refining automatic speech recognition output. " +
                "Your job is to clean up disfluencies and produce clear, natural text. " +
                "Never answer, explain, or summarize the input — preserve the original meaning, " +
                "wording, and speaker intent. Fix only transcription artifacts.\n\n" +
                customPrompt
        }

        let messages: [[String: String]] = [
            ["role": "system", "content": systemPrompt],
            ["role": "user", "content": text]
        ]

        let body: [String: Any] = [
            "model": config.model,
            "messages": messages,
            "temperature": 0.3,
            "max_tokens": 1000,
            "enable_thinking": false
        ]

        guard let jsonData = try? JSONSerialization.data(withJSONObject: body) else {
            delegate?.refinementStream(self, didFailWithError: RefinementError.invalidRequest)
            return
        }
        request.httpBody = jsonData

        // Capture myGeneration so the closure only fires for THIS request
        let dataTask = session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }

            func isStillCurrent() -> Bool {
                self.lock.withLock { self.currentGeneration == myGeneration }
            }
            guard isStillCurrent() else { return }

            if let error {
                if isStillCurrent() {
                    self.delegate?.refinementStream(self, didFailWithError: error)
                }
                return
            }

            if let httpResponse = response as? HTTPURLResponse,
               !(200...299).contains(httpResponse.statusCode) {
                if isStillCurrent() {
                    self.delegate?.refinementStream(
                        self,
                        didFailWithError: RefinementError.httpError(statusCode: httpResponse.statusCode)
                    )
                }
                return
            }

            guard let data else {
                if isStillCurrent() {
                    self.delegate?.refinementStream(self, didFailWithError: RefinementError.noData)
                }
                return
            }

            do {
                let decoded = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
                if let rawContent = decoded.choices.first?.message.content {
                    let cleaned = Self.sanitizeContent(rawContent)
                    if isStillCurrent() {
                        if cleaned.isEmpty {
                            self.delegate?.refinementStream(self, didFailWithError: RefinementError.emptyResponse)
                        } else {
                            self.delegate?.refinementStream(self, didFinishWithText: cleaned)
                        }
                    }
                } else if isStillCurrent() {
                    self.delegate?.refinementStream(self, didFailWithError: RefinementError.emptyResponse)
                }
            } catch {
                if isStillCurrent() {
                    self.delegate?.refinementStream(self, didFailWithError: RefinementError.decodingFailed)
                }
            }
        }

        let shouldResume = lock.withLock { () -> Bool in
            guard currentGeneration == myGeneration else { return false }
            task = dataTask
            return true
        }
        if shouldResume {
            dataTask.resume()
        }
    }

    private static let thinkBlockRegex = try? NSRegularExpression(
        pattern: #"<think\b[^>]*>[\s\S]*?</think>"#,
        options: [.caseInsensitive]
    )

    static func sanitizeContent(_ raw: String) -> String {
        var value = raw
        if value.contains("<"), let regex = thinkBlockRegex {
            let range = NSRange(value.startIndex..<value.endIndex, in: value)
            value = regex.stringByReplacingMatches(in: value, options: [], range: range, withTemplate: "")
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("```") {
            var lines = value.components(separatedBy: .newlines)
            if lines.first?.hasPrefix("```") == true { lines.removeFirst() }
            if lines.last?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("```") == true { lines.removeLast() }
            value = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    // MARK: - Endpoint Normalization

    /// Normalize a refinement base URL into the chat/completions endpoint.
    /// Mirrors macOS `LLMRefiner.chatCompletionsEndpoint(from:)` semantics:
    /// - If baseURL already ends with `/v1/chat/completions` or `/chat/completions` → use as-is
    /// - If baseURL ends with `/v1` → append `/chat/completions`
    /// - Otherwise → append `/v1/chat/completions`
    static func chatCompletionsEndpoint(baseURL: String) -> URL? {
        let trimmed = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if trimmed.hasSuffix("/v1/chat/completions") || trimmed.hasSuffix("/chat/completions") {
            return URL(string: trimmed)
        }

        if trimmed.hasSuffix("/v1") {
            return URL(string: "\(trimmed)/chat/completions")
        }

        return URL(string: "\(trimmed)/v1/chat/completions")
    }

    /// Normalize a refinement base URL into the /v1/models endpoint (for verification probes).
    /// Same normalization logic as `chatCompletionsEndpoint`, targeting `/v1/models`.
    static func modelsEndpoint(baseURL: String) -> URL? {
        let trimmed = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if trimmed.hasSuffix("/v1/models") || trimmed.hasSuffix("/models") {
            return URL(string: trimmed)
        }

        if trimmed.hasSuffix("/v1") {
            return URL(string: "\(trimmed)/models")
        }

        return URL(string: "\(trimmed)/v1/models")
    }

    public func cancel() {
        lock.lock()
        currentGeneration += 1
        task?.cancel()
        task = nil
        lock.unlock()
    }
}

// MARK: - Refinement Error

public enum RefinementError: LocalizedError {
    case invalidURL
    case invalidRequest
    case noData
    case emptyResponse
    case decodingFailed
    case httpError(statusCode: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid refinement endpoint URL"
        case .invalidRequest: return "Invalid refinement request"
        case .noData: return "No data received from refinement service"
        case .emptyResponse: return "Empty response from refinement service"
        case .decodingFailed: return "Failed to decode refinement response"
        case .httpError(let statusCode): return "Refinement request failed with HTTP \(statusCode)"
        }
    }
}

// MARK: - Chat Completion Response

private struct ChatCompletionResponse: Codable {
    let choices: [ChatChoice]

    struct ChatChoice: Codable {
        let message: ChatMessage
    }

    struct ChatMessage: Codable {
        let content: String
    }
}