import Foundation

protocol WebSocketTransport: AnyObject {
    func sendText(_ text: String) async throws
    func sendBinary(_ data: Data) async throws
    func receive() async throws -> URLSessionWebSocketTask.Message
    func cancel(code: URLSessionWebSocketTask.CloseCode, reason: Data?)
}

final class URLSessionWebSocketTransport: WebSocketTransport {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
    }

    func sendText(_ text: String) async throws {
        try await withTaskCancellationHandler {
            try await task.send(.string(text))
        } onCancel: { [task] in
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    func sendBinary(_ data: Data) async throws {
        try await withTaskCancellationHandler {
            try await task.send(.data(data))
        } onCancel: { [task] in
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    func receive() async throws -> URLSessionWebSocketTask.Message {
        try await withTaskCancellationHandler {
            try await task.receive()
        } onCancel: { [task] in
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    func cancel(code: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        task.cancel(with: code, reason: reason)
    }
}

struct URLSessionWebSocketTransportFactory {
    private static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    let session: URLSession

    init(session: URLSession = URLSessionWebSocketTransportFactory.defaultSession) {
        self.session = session
    }

    func makeTransport(request: URLRequest) -> WebSocketTransport {
        let task = session.webSocketTask(with: request)
        task.resume()
        return URLSessionWebSocketTransport(task: task)
    }
}
