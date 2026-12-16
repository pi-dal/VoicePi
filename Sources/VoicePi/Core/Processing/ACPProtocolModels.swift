import Foundation

enum ACPRequestID: Hashable, Codable, Sendable {
    case int(Int)
    case string(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intValue = try? container.decode(Int.self) {
            self = .int(intValue)
            return
        }
        if let stringValue = try? container.decode(String.self) {
            self = .string(stringValue)
            return
        }
        throw DecodingError.typeMismatch(
            ACPRequestID.self,
            DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "Expected integer or string JSON-RPC request ID."
            )
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .int(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        }
    }
}

enum ACPWireError: Error, Equatable, LocalizedError, Sendable {
    case invalidJSON(String)
    case rpcError(code: Int, message: String)
    case protocolViolation(String)
    case processTerminated(Int32, stderr: String)
    case timeout
    case cancelled
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            return "Invalid ACP JSON message: \(detail)"
        case .rpcError(let code, let message):
            return "ACP error (\(code)): \(message)"
        case .protocolViolation(let detail):
            return "ACP protocol error: \(detail)"
        case .processTerminated(let status, let stderr):
            let trimmedStderr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedStderr.isEmpty {
                return "ACP process exited with status \(status)."
            }
            return "ACP process exited with status \(status): \(trimmedStderr)"
        case .timeout:
            return "ACP agent timed out."
        case .cancelled:
            return "ACP request was cancelled."
        case .launchFailed(let message):
            return "ACP agent launch failed: \(message)"
        }
    }
}

struct ACPJSONRPCErrorPayload: Codable, Equatable, Sendable {
    let code: Int
    let message: String
}

struct ACPJSONRPCRequest<Params: Encodable & Sendable>: Encodable, Sendable {
    let jsonrpc: String
    let id: ACPRequestID
    let method: String
    let params: Params

    init(jsonrpc: String = "2.0", id: ACPRequestID, method: String, params: Params) {
        self.jsonrpc = jsonrpc
        self.id = id
        self.method = method
        self.params = params
    }
}

struct ACPJSONRPCNotification<Params: Encodable & Sendable>: Encodable, Sendable {
    let jsonrpc: String
    let method: String
    let params: Params

    init(jsonrpc: String = "2.0", method: String, params: Params) {
        self.jsonrpc = jsonrpc
        self.method = method
        self.params = params
    }
}

struct ACPJSONRPCResponse<Result: Encodable & Sendable>: Encodable, Sendable {
    let jsonrpc: String
    let id: ACPRequestID
    let result: Result

    init(jsonrpc: String = "2.0", id: ACPRequestID, result: Result) {
        self.jsonrpc = jsonrpc
        self.id = id
        self.result = result
    }
}

struct ACPJSONRPCErrorResponse: Encodable, Equatable, Sendable {
    let jsonrpc: String
    let id: ACPRequestID
    let error: ACPJSONRPCErrorPayload

    init(jsonrpc: String = "2.0", id: ACPRequestID, error: ACPJSONRPCErrorPayload) {
        self.jsonrpc = jsonrpc
        self.id = id
        self.error = error
    }
}

enum ACPIncomingMessage: Equatable, Sendable {
    case response(id: ACPRequestID, result: Data?, error: ACPJSONRPCErrorPayload?)
    case notification(method: String, params: Data?)
    case serverRequest(id: ACPRequestID, method: String, params: Data?)
}

struct ACPNDJSONLineBuffer: Sendable {
    let maxLineBytes: Int
    private var buffer = Data()

    init(maxLineBytes: Int = 4 * 1024 * 1024) {
        self.maxLineBytes = max(1, maxLineBytes)
    }

    mutating func append(_ chunk: Data) throws -> [Data] {
        guard !chunk.isEmpty else { return [] }

        var lines: [Data] = []
        var segmentStart = chunk.startIndex

        while let newlineIndex = chunk[segmentStart...].firstIndex(of: 0x0A) {
            let segment = chunk[segmentStart..<newlineIndex]
            let line: Data
            if buffer.isEmpty {
                if segment.count > maxLineBytes + 1 {
                    throw overflowError()
                }
                line = Self.stripTrailingCarriageReturn(Data(segment))
            } else {
                if buffer.count + segment.count > maxLineBytes + 1 {
                    buffer.removeAll(keepingCapacity: false)
                    throw overflowError()
                }
                buffer.append(contentsOf: segment)
                line = Self.stripTrailingCarriageReturn(buffer)
                buffer.removeAll(keepingCapacity: true)
            }

            if line.count > maxLineBytes {
                throw overflowError()
            }

            if !Self.isBlankLine(line) {
                lines.append(line)
            }

            segmentStart = chunk.index(after: newlineIndex)
        }

        if segmentStart < chunk.endIndex {
            let remainder = chunk[segmentStart..<chunk.endIndex]
            let endsWithCR = remainder.last == 0x0D
            let effectiveLength = buffer.count + remainder.count - (endsWithCR ? 1 : 0)
            if effectiveLength > maxLineBytes {
                buffer.removeAll(keepingCapacity: false)
                throw overflowError()
            }
            buffer.append(contentsOf: remainder)
        }

        return lines
    }

    mutating func finish() throws -> [Data] {
        guard !buffer.isEmpty else { return [] }
        let line = Self.stripTrailingCarriageReturn(buffer)
        buffer.removeAll(keepingCapacity: false)

        if line.count > maxLineBytes {
            throw overflowError()
        }

        return Self.isBlankLine(line) ? [] : [line]
    }

    private func overflowError() -> ACPWireError {
        .protocolViolation("ACP NDJSON line exceeded maximum size of \(maxLineBytes) bytes.")
    }

    private static func stripTrailingCarriageReturn(_ data: Data) -> Data {
        guard data.last == 0x0D else { return data }
        return Data(data.dropLast())
    }

    private static func isBlankLine(_ data: Data) -> Bool {
        data.allSatisfy { $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }
    }
}

enum ACPNDJSONCodec {
    static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]

        var data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            throw ACPWireError.invalidJSON(error.localizedDescription)
        }

        if data.contains(0x0A) || data.contains(0x0D) {
            throw ACPWireError.protocolViolation("Encoded ACP JSON payload contains an unescaped newline.")
        }

        data.append(0x0A)
        return data
    }

    static func decodeIncomingMessage(from lineData: Data) throws -> ACPIncomingMessage {
        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: lineData, options: [.fragmentsAllowed])
        } catch {
            throw ACPWireError.invalidJSON(error.localizedDescription)
        }

        guard let object = jsonObject as? [String: Any] else {
            throw ACPWireError.protocolViolation("ACP message must be a JSON object.")
        }

        if let rawVersion = object["jsonrpc"], !(rawVersion is NSNull) {
            guard let version = rawVersion as? String, version == "2.0" else {
                throw ACPWireError.protocolViolation("Unsupported JSON-RPC version.")
            }
        }

        let requestID: ACPRequestID?
        if let rawID = object["id"], !(rawID is NSNull) {
            guard let parsedID = parseRequestID(rawID) else {
                throw ACPWireError.protocolViolation("Invalid JSON-RPC request ID.")
            }
            requestID = parsedID
        } else {
            requestID = nil
        }

        let method: String?
        if let rawMethod = object["method"], !(rawMethod is NSNull) {
            guard let methodName = rawMethod as? String, !methodName.isEmpty else {
                throw ACPWireError.protocolViolation("Invalid JSON-RPC method.")
            }
            method = methodName
        } else {
            method = nil
        }

        switch (requestID, method) {
        case (let id?, let methodName?):
            return .serverRequest(
                id: id,
                method: methodName,
                params: try serializeJSONFragment(object["params"])
            )

        case (let id?, nil):
            return .response(
                id: id,
                result: try serializeJSONFragment(object["result"]),
                error: try decodeErrorPayload(from: object["error"])
            )

        case (nil, let methodName?):
            return .notification(
                method: methodName,
                params: try serializeJSONFragment(object["params"])
            )

        case (nil, nil):
            throw ACPWireError.protocolViolation("JSON-RPC message must contain id or method.")
        }
    }

    private static func parseRequestID(_ rawValue: Any) -> ACPRequestID? {
        if let stringValue = rawValue as? String {
            return .string(stringValue)
        }
        if let number = rawValue as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return nil
            }
            if let intValue = Int(exactly: number) {
                return .int(intValue)
            }
        }
        return nil
    }

    private static func serializeJSONFragment(_ value: Any?) throws -> Data? {
        guard let value, !(value is NSNull) else { return nil }
        do {
            let options: JSONSerialization.WritingOptions = JSONSerialization.isValidJSONObject(value)
                ? [.sortedKeys, .withoutEscapingSlashes]
                : [.fragmentsAllowed, .withoutEscapingSlashes]
            return try JSONSerialization.data(withJSONObject: value, options: options)
        } catch {
            throw ACPWireError.protocolViolation(
                "Failed to serialize JSON-RPC payload fragment: \(error.localizedDescription)"
            )
        }
    }

    private static func decodeErrorPayload(from rawError: Any?) throws -> ACPJSONRPCErrorPayload? {
        guard let rawError, !(rawError is NSNull) else { return nil }
        guard JSONSerialization.isValidJSONObject(rawError) else {
            throw ACPWireError.protocolViolation("Invalid JSON-RPC error payload.")
        }
        do {
            let errorData = try JSONSerialization.data(withJSONObject: rawError, options: [])
            return try JSONDecoder().decode(ACPJSONRPCErrorPayload.self, from: errorData)
        } catch {
            throw ACPWireError.protocolViolation("Invalid JSON-RPC error payload.")
        }
    }
}

struct ACPClientFileSystemCapabilities: Codable, Equatable, Sendable {
    let readTextFile: Bool
    let writeTextFile: Bool

    init(readTextFile: Bool = false, writeTextFile: Bool = false) {
        self.readTextFile = readTextFile
        self.writeTextFile = writeTextFile
    }
}

struct ACPClientCapabilities: Codable, Equatable, Sendable {
    let fs: ACPClientFileSystemCapabilities
    let terminal: Bool

    init(fs: ACPClientFileSystemCapabilities = .init(), terminal: Bool = false) {
        self.fs = fs
        self.terminal = terminal
    }
}

struct ACPClientInfo: Codable, Equatable, Sendable {
    let name: String
    let title: String?
    let version: String

    init(name: String, title: String? = nil, version: String) {
        self.name = name
        self.title = title
        self.version = version
    }
}

struct ACPInitializeParams: Codable, Equatable, Sendable {
    let protocolVersion: Int
    let clientCapabilities: ACPClientCapabilities
    let clientInfo: ACPClientInfo

    init(
        protocolVersion: Int = 1,
        clientCapabilities: ACPClientCapabilities = .init(),
        clientInfo: ACPClientInfo
    ) {
        self.protocolVersion = protocolVersion
        self.clientCapabilities = clientCapabilities
        self.clientInfo = clientInfo
    }
}

struct ACPAgentInfo: Codable, Equatable, Sendable {
    let name: String
    let title: String?
    let version: String?

    init(name: String, title: String? = nil, version: String? = nil) {
        self.name = name
        self.title = title
        self.version = version
    }

    private enum CodingKeys: String, CodingKey {
        case name, title, version
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let title = try container.decodeIfPresent(String.self, forKey: .title)
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? title ?? ""
        self.title = title
        self.version = try container.decodeIfPresent(String.self, forKey: .version)
    }
}

struct ACPAgentCapabilities: Codable, Equatable, Sendable {
    let loadSession: Bool?

    init(loadSession: Bool? = nil) {
        self.loadSession = loadSession
    }
}

struct ACPInitializeResult: Codable, Equatable, Sendable {
    let protocolVersion: Int
    let agentCapabilities: ACPAgentCapabilities?
    let agentInfo: ACPAgentInfo?

    init(
        protocolVersion: Int,
        agentCapabilities: ACPAgentCapabilities? = nil,
        agentInfo: ACPAgentInfo? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.agentCapabilities = agentCapabilities
        self.agentInfo = agentInfo
    }

    private enum CodingKeys: String, CodingKey {
        case protocolVersion, agentCapabilities, agentInfo
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.protocolVersion = try container.decodeIfPresent(Int.self, forKey: .protocolVersion) ?? 1
        self.agentCapabilities = try? container.decode(ACPAgentCapabilities.self, forKey: .agentCapabilities)
        self.agentInfo = try? container.decode(ACPAgentInfo.self, forKey: .agentInfo)
    }
}

struct ACPMCPServerDescriptor: Codable, Equatable, Sendable {
    let name: String
    let command: String?
    let args: [String]?

    init(name: String, command: String? = nil, args: [String]? = nil) {
        self.name = name
        self.command = command
        self.args = args
    }
}

struct ACPSessionNewParams: Codable, Equatable, Sendable {
    let cwd: String
    let mcpServers: [ACPMCPServerDescriptor]

    init(cwd: String, mcpServers: [ACPMCPServerDescriptor] = []) {
        self.cwd = cwd
        self.mcpServers = mcpServers
    }
}

struct ACPSessionNewResult: Decodable, Equatable, Sendable {
    let sessionId: String
    let configOptions: [ACPSessionConfigOption]?

    init(sessionId: String, configOptions: [ACPSessionConfigOption]? = nil) {
        self.sessionId = sessionId
        self.configOptions = configOptions
    }

    private enum CodingKeys: String, CodingKey {
        case sessionId, configOptions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sessionId = try container.decode(String.self, forKey: .sessionId)
        self.configOptions = try? container.decode([ACPSessionConfigOption].self, forKey: .configOptions)
    }
}

struct ACPContentBlock: Codable, Equatable, Sendable {
    let type: String
    let text: String?

    init(type: String, text: String? = nil) {
        self.type = type
        self.text = text
    }

    static func text(_ value: String) -> ACPContentBlock {
        ACPContentBlock(type: "text", text: value)
    }
}

struct ACPSessionPromptParams: Codable, Equatable, Sendable {
    let sessionId: String
    let prompt: [ACPContentBlock]
}

struct ACPSessionPromptResult: Codable, Equatable, Sendable {
    let stopReason: String?

    init(stopReason: String? = nil) {
        self.stopReason = stopReason
    }
}

struct ACPSessionCancelParams: Codable, Equatable, Sendable {
    let sessionId: String
}

enum ACPSessionUpdate: Decodable, Equatable, Sendable {
    case agentMessageChunk(String)
    case agentThoughtChunk(String)
    case toolCall(title: String?, kind: String?, status: String?)
    case other(kind: String)

    private enum CodingKeys: String, CodingKey {
        case sessionUpdate, type, content, text, title, kind, status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let updateKind = try container.decodeIfPresent(String.self, forKey: .sessionUpdate)
            ?? container.decodeIfPresent(String.self, forKey: .type)
            ?? "unknown"

        switch updateKind {
        case "agent_message_chunk":
            self = .agentMessageChunk(Self.decodeChunkText(from: container))
        case "agent_thought_chunk":
            self = .agentThoughtChunk(Self.decodeChunkText(from: container))
        case "tool_call", "tool_call_update":
            self = .toolCall(
                title: try container.decodeIfPresent(String.self, forKey: .title),
                kind: try container.decodeIfPresent(String.self, forKey: .kind),
                status: try container.decodeIfPresent(String.self, forKey: .status)
            )
        default:
            self = .other(kind: updateKind)
        }
    }

    private static func decodeChunkText(from container: KeyedDecodingContainer<CodingKeys>) -> String {
        if let contentBlock = try? container.decode(ACPContentBlock.self, forKey: .content) {
            return contentBlock.text ?? ""
        }
        if let legacyString = try? container.decode(String.self, forKey: .content) {
            return legacyString
        }
        if let directText = try? container.decode(String.self, forKey: .text) {
            return directText
        }
        return ""
    }
}

struct ACPSessionUpdateParams: Decodable, Equatable, Sendable {
    let sessionId: String?
    let update: ACPSessionUpdate

    init(sessionId: String? = nil, update: ACPSessionUpdate) {
        self.sessionId = sessionId
        self.update = update
    }
}

struct ACPPermissionToolCall: Decodable, Equatable, Sendable {
    let toolCallId: String?
    let title: String?
    let kind: String?

    init(toolCallId: String? = nil, title: String? = nil, kind: String? = nil) {
        self.toolCallId = toolCallId
        self.title = title
        self.kind = kind
    }
}

struct ACPPermissionOption: Decodable, Equatable, Sendable {
    let optionId: String
    let name: String?
    let kind: String?

    init(optionId: String, name: String? = nil, kind: String? = nil) {
        self.optionId = optionId
        self.name = name
        self.kind = kind
    }
}

struct ACPPermissionRequestParams: Decodable, Equatable, Sendable {
    let sessionId: String?
    let toolCall: ACPPermissionToolCall?
    let options: [ACPPermissionOption]

    init(sessionId: String? = nil, toolCall: ACPPermissionToolCall? = nil, options: [ACPPermissionOption]) {
        self.sessionId = sessionId
        self.toolCall = toolCall
        self.options = options
    }

    private enum CodingKeys: String, CodingKey {
        case sessionId, toolCall, options
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sessionId = try container.decodeIfPresent(String.self, forKey: .sessionId)
        self.toolCall = try container.decodeIfPresent(ACPPermissionToolCall.self, forKey: .toolCall)
        self.options = try container.decodeIfPresent([ACPPermissionOption].self, forKey: .options) ?? []
    }
}

enum ACPPermissionOutcome: Equatable, Encodable, Sendable {
    case selected(optionId: String)
    case cancelled

    private enum CodingKeys: String, CodingKey {
        case outcome, optionId
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .selected(let optionId):
            try container.encode("selected", forKey: .outcome)
            try container.encode(optionId, forKey: .optionId)
        case .cancelled:
            try container.encode("cancelled", forKey: .outcome)
        }
    }
}

struct ACPPermissionResponseResult: Encodable, Equatable, Sendable {
    let outcome: ACPPermissionOutcome
}

enum ACPPermissionDecisionResolver {
    static func resolve(
        params: ACPPermissionRequestParams,
        policy: ACPPermissionPolicy
    ) -> ACPPermissionOutcome {
        if policy.allows(toolKind: params.toolCall?.kind) {
            if let option = firstOption(in: params.options, matchingKinds: ["allow_once", "allow_always"]) {
                return .selected(optionId: option.optionId)
            }
            return .cancelled
        }

        if let option = firstOption(in: params.options, matchingKinds: ["reject_once", "reject_always"]) {
            return .selected(optionId: option.optionId)
        }
        return .cancelled
    }

    private static func firstOption(
        in options: [ACPPermissionOption],
        matchingKinds preferredKinds: [String]
    ) -> ACPPermissionOption? {
        for preferredKind in preferredKinds {
            if let match = options.first(where: {
                $0.kind?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == preferredKind
            }) {
                return match
            }
        }
        return nil
    }
}

enum ACPPromptComposer {
    static func buildPromptText(
        instructions: String,
        transcript: String
    ) -> String {
        let trimmedInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedInstructions.isEmpty else {
            return trimmedTranscript
        }

        return """
        \(trimmedInstructions)

        <Transcript>
        \(trimmedTranscript)
        </Transcript>
        """
    }
}
