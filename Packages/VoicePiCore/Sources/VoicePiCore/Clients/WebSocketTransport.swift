import Foundation

public protocol WebSocketTransport: AnyObject, Sendable {
    func sendText(_ text: String) async throws
    func sendBinary(_ data: Data) async throws
    func receive() async throws -> URLSessionWebSocketTask.Message
    func cancel(code: URLSessionWebSocketTask.CloseCode, reason: Data?)
}

public final class URLSessionWebSocketTransport: WebSocketTransport, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(task: URLSessionWebSocketTask) {
        self.task = task
    }

    public func sendText(_ text: String) async throws {
        try await withTaskCancellationHandler {
            try await task.send(.string(text))
        } onCancel: { [task] in
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    public func sendBinary(_ data: Data) async throws {
        try await withTaskCancellationHandler {
            try await task.send(.data(data))
        } onCancel: { [task] in
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    public func receive() async throws -> URLSessionWebSocketTask.Message {
        try await withTaskCancellationHandler {
            try await task.receive()
        } onCancel: { [task] in
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    public func cancel(code: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        task.cancel(with: code, reason: reason)
    }
}

public struct URLSessionWebSocketTransportFactory: Sendable {
    public let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func makeTransport(request: URLRequest) -> WebSocketTransport {
        let task = session.webSocketTask(with: request)
        task.resume()
        return URLSessionWebSocketTransport(task: task)
    }
}
