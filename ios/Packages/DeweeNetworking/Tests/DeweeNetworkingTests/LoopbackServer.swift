import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// A real HTTP server on the loopback interface, for behavior a `URLProtocol` stub cannot show,
/// such as what a session does with a redirect. Answers one request per connection.
final class LoopbackServer: @unchecked Sendable {
    // @unchecked: `count` is guarded by `lock`; the socket is set once, before the thread starts.
    private let lock = NSLock()
    private var count = 0
    private let socketDescriptor: Int32
    let url: URL

    var requestCount: Int { lock.withLock { count } }

    init(answer: @escaping @Sendable (String) -> String) throws {
        #if canImport(Glibc)
        let kind = Int32(SOCK_STREAM.rawValue)
        #else
        let kind = SOCK_STREAM
        #endif
        let listener = socket(AF_INET, kind, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isListening = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && listen(listener, 8) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        guard listener >= 0, isListening else { throw URLError(.cannotConnectToHost) }
        socketDescriptor = listener
        url = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/")!
        Thread.detachNewThread { [weak self] in
            while true {
                let connection = accept(listener, nil, nil)
                guard connection >= 0 else { return }
                let request = Self.readRequest(connection)
                self?.lock.withLock { self?.count += 1 }
                let bytes = Array(answer(request).utf8)
                _ = send(connection, bytes, bytes.count, 0)
                close(connection)
            }
        }
    }

    func stop() {
        shutdown(socketDescriptor, Int32(SHUT_RDWR))
        close(socketDescriptor)
    }

    /// Reads the head and the announced body, so closing the connection never resets it.
    private static func readRequest(_ connection: Int32) -> String {
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while received.count < 65_536 {
            let read = recv(connection, &buffer, buffer.count, 0)
            guard read > 0 else { break }
            received.append(contentsOf: buffer[0..<read])
            let text = String(decoding: received, as: UTF8.self)
            guard let head = text.range(of: "\r\n\r\n") else { continue }
            let announced = text[..<head.lowerBound].components(separatedBy: "\r\n")
                .first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
            if text[head.upperBound...].utf8.count >= announced { break }
        }
        return String(decoding: received, as: UTF8.self)
    }
}
