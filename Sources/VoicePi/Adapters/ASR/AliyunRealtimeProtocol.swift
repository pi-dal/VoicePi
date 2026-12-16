import Foundation

enum AliyunRealtimeProtocolError: LocalizedError, Equatable {
    case invalidEndpoint
    case invalidMessage
    case unsupportedEvent(String)
    case serializationFailed

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Invalid Aliyun realtime websocket endpoint."
        case .invalidMessage:
            return "Invalid Aliyun realtime websocket message."
        case .unsupportedEvent(let event):
            return "Unsupported Aliyun realtime event: \(event)"
        case .serializationFailed:
            return "Failed to serialize Aliyun realtime message."
        }
    }
}

enum AliyunRealtimeServerEvent: Equatable {
    case taskStarted(taskID: String)
    case resultGenerated(text: String, endTime: Int?, isHeartbeat: Bool)
    case taskFinished(taskID: String)
    case taskFailed(taskID: String, code: String, message: String)
}

enum AliyunRealtimeProtocol {
    static let websocketPath = "/api-ws/v1/inference"
    static let pcmChunkSize = 3_200
    static let sampleRate = 16_000

    static func normalizeWebSocketEndpoint(from raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AliyunRealtimeProtocolError.invalidEndpoint
        }

        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: candidate) else {
            throw AliyunRealtimeProtocolError.invalidEndpoint
        }

        guard
            let scheme = components.scheme?.lowercased(),
            let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
            !host.isEmpty
        else {
            throw AliyunRealtimeProtocolError.invalidEndpoint
        }

        guard ["http", "https", "ws", "wss"].contains(scheme) else {
            throw AliyunRealtimeProtocolError.invalidEndpoint
        }

        var wsComponents = URLComponents()
        wsComponents.scheme = "wss"
        wsComponents.host = host
        wsComponents.port = components.port
        wsComponents.path = websocketPath
        wsComponents.queryItems = components.queryItems

        guard let normalized = wsComponents.url else {
            throw AliyunRealtimeProtocolError.invalidEndpoint
        }
        return normalized
    }

    static func makeHandshakeHeaders(apiKey: String, workspace: String?) -> [String: String] {
        var headers: [String: String] = ["Authorization": "bearer \(apiKey)"]
        let trimmedWorkspace = workspace?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedWorkspace.isEmpty {
            headers["X-DashScope-WorkSpace"] = trimmedWorkspace
        }
        return headers
    }

    static func makeStartMessage(taskID: String, model: String) throws -> String {
        let object: [String: Any] = [
            "header": [
                "streaming": "duplex",
                "task_id": taskID,
                "action": "run-task"
            ],
            "payload": [
                "model": model,
                "task_group": "audio",
                "task": "asr",
                "function": "recognition",
                "input": [:],
                "parameters": [
                    "format": "pcm",
                    "sample_rate": sampleRate
                ]
            ]
        ]

        return try serializeJSON(object)
    }

    static func makeFinishMessage(taskID: String) throws -> String {
        let object: [String: Any] = [
            "header": [
                "task_id": taskID,
                "action": "finish-task"
            ],
            "payload": [
                "input": [:]
            ]
        ]
        return try serializeJSON(object)
    }

    private static let jsonDecoder = JSONDecoder()

    private struct FlexibleInt: Decodable {
        let value: Int

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let intVal = try? container.decode(Int.self) {
                self.value = intVal
            } else if let doubleVal = try? container.decode(Double.self) {
                self.value = Int(doubleVal)
            } else if let strVal = try? container.decode(String.self), let parsed = Int(strVal) {
                self.value = parsed
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an integer")
            }
        }
    }

    private struct AliyunServerEnvelope: Decodable {
        struct Header: Decodable {
            let event: String
            let taskID: String?
            let errorCode: String?
            let errorMessage: String?

            enum CodingKeys: String, CodingKey {
                case event
                case taskID = "task_id"
                case errorCode = "error_code"
                case errorMessage = "error_message"
            }
        }

        struct Sentence: Decodable {
            let text: String?
            let heartbeat: Bool?
            let endTime: FlexibleInt?

            enum CodingKeys: String, CodingKey {
                case text
                case heartbeat
                case endTime = "end_time"
            }
        }

        struct Output: Decodable {
            let sentence: Sentence?
        }

        struct Payload: Decodable {
            let output: Output?
            let sentence: Sentence?
        }

        let header: Header
        let payload: Payload?
    }

    static func parseServerMessage(_ text: String) throws -> AliyunRealtimeServerEvent {
        let data = Data(text.utf8)
        guard let envelope = try? jsonDecoder.decode(AliyunServerEnvelope.self, from: data) else {
            throw AliyunRealtimeProtocolError.invalidMessage
        }

        let header = envelope.header
        let taskID = header.taskID ?? ""

        switch header.event {
        case "task-started":
            return .taskStarted(taskID: taskID)
        case "task-finished":
            return .taskFinished(taskID: taskID)
        case "task-failed":
            let code = header.errorCode ?? "Unknown"
            let message = header.errorMessage ?? "Unknown error"
            return .taskFailed(taskID: taskID, code: code, message: message)
        case "result-generated":
            let sentence = envelope.payload?.output?.sentence ?? envelope.payload?.sentence
            return .resultGenerated(
                text: sentence?.text ?? "",
                endTime: sentence?.endTime?.value,
                isHeartbeat: sentence?.heartbeat ?? false
            )
        default:
            throw AliyunRealtimeProtocolError.unsupportedEvent(header.event)
        }
    }

    static func appendAndChunkPCM(
        pending: inout Data,
        incoming: Data,
        flushTail: Bool
    ) -> [Data] {
        RealtimePCMChunker.appendAndChunk(
            pending: &pending,
            incoming: incoming,
            chunkSize: pcmChunkSize,
            flushTail: flushTail
        )
    }

    private static func serializeJSON(_ object: [String: Any]) throws -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let string = String(data: data, encoding: .utf8) else {
            throw AliyunRealtimeProtocolError.serializationFailed
        }
        return string
    }
}
