import Foundation
import Network
import Synchronization

/// A web server of the test's own on this Mac only (127.0.0.1), so what Steinra asks and how it takes a bad answer is seen without
/// GitHub. Gone with the test that holds it.
final class TestServer: Sendable {
    /// What a path answers, as raw bytes; the connection closes after them, so an answer can be cut short.
    typealias Answer = @Sendable (_ path: String) -> Data?

    private let listener: NWListener
    private let asked = Mutex<[String]>([])
    /// Every request's head, as it came.
    var requests: [String] { asked.withLock { $0 } }
    let port: UInt16
    var address: String { "http://127.0.0.1:\(port)" }

    init(_ answer: @escaping Answer) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        let queue = DispatchQueue(label: "steinra-test-server")
        let kept = Mutex<(@Sendable (String) -> Void)?>(nil)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, _, _ in
                let head = String(decoding: data ?? Data(), as: UTF8.self)
                kept.withLock { $0 }?(head)
                // No answer at all: the connection stays open, as a server that hangs.
                guard let bytes = answer(String(head.split(separator: " ").dropFirst().first ?? "")) else { return }
                connection.send(content: bytes, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        port = try await withCheckedThrowingContinuation { ready in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: listener.stateUpdateHandler = nil; ready.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error): listener.stateUpdateHandler = nil; ready.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        kept.withLock { $0 = { [weak self] head in self?.asked.withLock { $0.append(head) } } }
    }

    deinit { listener.cancel() }

    static func ok(_ body: Data, length: Int? = nil) -> Data {
        Data("HTTP/1.1 200 OK\r\nContent-Length: \(length ?? body.count)\r\nSet-Cookie: who=me\r\nConnection: close\r\n\r\n".utf8) + body
    }
    /// Without a length, as a server that says nothing about how much is coming.
    static func endless(_ body: Data) -> Data { Data("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n".utf8) + body }
    static func refusal(_ status: Int) -> Data { Data("HTTP/1.1 \(status) No\r\nContent-Length: 2\r\nConnection: close\r\n\r\nno".utf8) }
    static func sentOn(to address: String) -> Data { Data("HTTP/1.1 302 Found\r\nLocation: \(address)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8) }
}
