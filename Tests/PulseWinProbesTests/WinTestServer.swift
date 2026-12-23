import Foundation
import WinSDK

/// A web server of the test's own on this PC only (127.0.0.1), the Mac's `TestServer` on Winsock: what Steinra asks and how it takes
/// a bad answer is seen without GitHub. Gone with the test that holds it.
final class WinTestServer: @unchecked Sendable {
    /// What a path answers, as raw bytes; the connection closes after them, so an answer can be cut short. nil: no answer at all.
    typealias Answer = @Sendable (_ path: String) -> Data?

    private let lock = NSLock()
    private var asked: [String] = []
    private var hanging: [SOCKET] = []
    private let listener: SOCKET
    let port: UInt16
    var address: String { "http://127.0.0.1:\(port)" }
    /// Every request's head, as it came.
    var requests: [String] { lock.withLock { asked } }

    struct NotReady: Error {}

    init(_ answer: @escaping Answer) throws {
        var data = WSADATA()
        guard WSAStartup(0x0202, &data) == 0 else { throw NotReady() }
        listener = socket(AF_INET, SOCK_STREAM, 0)
        guard listener != INVALID_SOCKET else { throw NotReady() }
        var place = sockaddr_in()
        place.sin_family = ADDRESS_FAMILY(AF_INET)
        place.sin_addr.S_un.S_addr = UInt32(0x7F00_0001).bigEndian
        var length = Int32(MemoryLayout<sockaddr_in>.size)
        let listener = listener
        let ready = withUnsafeMutablePointer(to: &place) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) == 0 && listen(listener, 8) == 0 && getsockname(listener, $0, &length) == 0 }
        }
        guard ready else { throw NotReady() }
        port = UInt16(bigEndian: place.sin_port)
        Thread { [weak self] in
            while true {
                let connection = accept(listener, nil, nil)
                guard connection != INVALID_SOCKET else { return }  // closed with the test
                var bytes = [CChar](repeating: 0, count: 1 << 16)
                let got = recv(connection, &bytes, Int32(bytes.count), 0)
                let head = String(decoding: bytes.prefix(Int(max(0, got))).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                self?.lock.withLock { self?.asked.append(head) }
                guard let reply = answer(String(head.split(separator: " ").dropFirst().first ?? "")) else {
                    self?.lock.withLock { self?.hanging.append(connection) }
                    continue
                }
                var left = [UInt8](reply).map { CChar(bitPattern: $0) }[...]
                while !left.isEmpty {
                    let sent = left.withUnsafeBufferPointer { send(connection, $0.baseAddress, Int32($0.count), 0) }
                    guard sent > 0 else { break }
                    left = left.dropFirst(Int(sent))
                }
                shutdown(connection, 1)  // SD_SEND: what was sent still arrives
                _ = recv(connection, &bytes, Int32(bytes.count), 0)
                closesocket(connection)
            }
        }.start()
    }

    deinit {
        closesocket(listener)
        hanging.forEach { closesocket($0) }
        WSACleanup()
    }

    static func ok(_ body: Data, length: Int? = nil) -> Data {
        Data("HTTP/1.1 200 OK\r\nContent-Length: \(length ?? body.count)\r\nSet-Cookie: who=me\r\nConnection: close\r\n\r\n".utf8) + body
    }
    /// Without a length, as a server that says nothing about how much is coming.
    static func endless(_ body: Data) -> Data { Data("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n".utf8) + body }
    static func refusal(_ status: Int) -> Data { Data("HTTP/1.1 \(status) No\r\nContent-Length: 2\r\nConnection: close\r\n\r\nno".utf8) }
    static func sentOn(to address: String) -> Data { Data("HTTP/1.1 302 Found\r\nLocation: \(address)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8) }
}
