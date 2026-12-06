import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// A deliberately small HTTP/1.1 server for the local web app: loopback by default (the menu bar
/// can open it to the local network for phones), keep-alive connections, no TLS.
/// Plain BSD sockets so it builds on macOS and Linux.
public final class HTTPServer: @unchecked Sendable {
    public struct Request: Sendable {
        public var method: String
        public var path: String
        public var query: [String: String]
        public var headers: [String: String]   // lower-cased names
        public var body: Data

        public init(method: String, path: String, query: [String: String] = [:], headers: [String: String] = [:], body: Data = Data()) {
            self.method = method; self.path = path; self.query = query; self.headers = headers; self.body = body
        }
    }

    public struct Response: Sendable {
        public var status: Int
        public var headers: [String: String]
        public var body: Data

        public init(status: Int = 200, headers: [String: String] = [:], body: Data = Data()) {
            self.status = status; self.headers = headers; self.body = body
        }
        public static func text(_ s: String, status: Int = 200, type: String = "text/plain; charset=utf-8") -> Response {
            Response(status: status, headers: ["Content-Type": type], body: Data(s.utf8))
        }
        public static func json<T: Encodable>(_ value: T, status: Int = 200) -> Response {
            let data = (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
            return Response(status: status, headers: ["Content-Type": "application/json"], body: data)
        }
    }

    public typealias Handler = @Sendable (Request) async -> Response

    private let handler: Handler
    private var listenFD: Int32 = -1
    /// Bumped by `stop()`, so connections kept alive by a browser end with the listener they came from.
    private var generation = 0
    private let lock = NSLock()
    /// How long a kept-alive connection may sit idle before its thread gives up on it.
    static let idleSeconds = 8
    /// How long a request that has started may stall between reads.
    static let readSeconds = 15
    public private(set) var port: UInt16 = 0
    /// Uploads from phones include .zip files of whole albums.
    public var maxBodyBytes = 512 * 1024 * 1024

    public init(handler: @escaping Handler) { self.handler = handler }

    /// Binds 127.0.0.1, or every interface when `lan` is true (so phones on the same network can
    /// connect). Tries `preferredPort` first (so bookmarks keep working), then any free port.
    @discardableResult
    public func start(preferredPort: UInt16 = 0, lan: Bool = false) throws -> UInt16 {
        for candidate in Set([preferredPort, 0]).sorted(by: >) {
            if let bound = try? listenSocket(port: candidate, address: lan ? "0.0.0.0" : "127.0.0.1") { port = bound; break }
        }
        guard listenFD >= 0 else { throw POSIXError(.EADDRINUSE) }
        let fd = listenFD
        let generation = lock.withLock { self.generation }
        let thread = Thread { [weak self] in
            while true {
                let client = accept(fd, nil, nil)
                guard let server = self, server.listenFD == fd else { if client >= 0 { close(client) }; return }
                // Out of file descriptors (or similar): wait instead of spinning a core.
                if client < 0 { usleep(50_000); continue }
                Thread { server.serve(client, generation: generation) }.start()
            }
        }
        thread.name = "faceorb-http"
        thread.start()
        return port
    }

    public func stop() {
        let fd = listenFD
        listenFD = -1
        lock.withLock { generation += 1 }
        if fd >= 0 { shutdown(fd, Int32(SHUT_RDWR)); close(fd) }
    }

    /// IPv4 addresses of this machine's network interfaces, excluding loopback and link-local,
    /// Wi-Fi/Ethernet (`en…`) first. These are what a phone on the same network can reach.
    public static func lanAddresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var found: [(name: String, ip: String)] = []
        for ifa in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ifa.pointee.ifa_flags)
            guard let sa = ifa.pointee.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET),
                  flags & Int32(IFF_UP) != 0, flags & Int32(IFF_LOOPBACK) == 0 else { continue }
            let ip = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { String(cString: inet_ntoa($0.pointee.sin_addr)) }
            if ip.hasPrefix("169.254.") || ip.hasPrefix("127.") { continue }
            found.append((String(cString: ifa.pointee.ifa_name), ip))
        }
        return found.sorted { ($0.name.hasPrefix("en") ? 0 : 1, $0.name) < ($1.name.hasPrefix("en") ? 0 : 1, $1.name) }.map(\.ip)
    }

    /// Not named `bind` or `listen`: a method with either name would hide the libc call inside the class.
    private func listenSocket(port: UInt16, address: String) throws -> UInt16 {
        #if os(Linux)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        #if !os(Linux)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr(address)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard ok == 0, listen(fd, 64) == 0 else { close(fd); throw POSIXError(.EADDRINUSE) }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        listenFD = fd
        return UInt16(bigEndian: bound.sin_port)
    }

    /// Serves requests on one connection until the client closes it, asks to, goes idle or sends
    /// something unreadable.
    private func serve(_ fd: Int32, generation: Int) {
        defer { close(fd) }
        var on: Int32 = 1
        // Headers and body go out as separate writes; without this the second waits for an ACK.
        setsockopt(fd, Int32(IPPROTO_TCP), TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
        #if !os(Linux)
        // A browser closing early must not kill the app.
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        let handler = self.handler
        var buffer = Data()   // bytes read past the end of a request belong to the next one
        var first = true
        while let (request, wantsMore) = readRequest(fd, buffer: &buffer, idleSeconds: first ? Self.readSeconds : Self.idleSeconds) {
            first = false
            // Bridge to async: this is a plain thread, so waiting here never blocks Swift's task pool.
            let box = ResponseBox()
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                box.value = await handler(request)
                done.signal()
            }
            done.wait()
            let keepAlive = wantsMore && box.value != nil && lock.withLock { self.generation } == generation
            guard write(box.value ?? .text("error", status: 500), to: fd, keepAlive: keepAlive), keepAlive else { return }
        }
    }

    private final class ResponseBox: @unchecked Sendable { var value: Response? }

    private static func setReadTimeout(_ fd: Int32, seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Reads one request, taking exactly `Content-Length` body bytes. Returns the request and whether
    /// the client wants the connection kept open; nil on EOF, a timeout or a request it can't frame.
    private func readRequest(_ fd: Int32, buffer: inout Data, idleSeconds: Int) -> (Request, Bool)? {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let separator = Data("\r\n\r\n".utf8)
        var headerEnd = buffer.range(of: separator)
        var waiting = buffer.isEmpty
        Self.setReadTimeout(fd, seconds: waiting ? idleSeconds : Self.readSeconds)
        while headerEnd == nil {
            if buffer.count > 64 * 1024 { return nil }
            let n = recv(fd, &chunk, chunk.count, 0)
            guard n > 0 else { return nil }
            if waiting { waiting = false; Self.setReadTimeout(fd, seconds: Self.readSeconds) }
            // The separator may straddle two reads, so look again from just before the new bytes.
            let from = max(buffer.startIndex, buffer.endIndex - (separator.count - 1))
            buffer.append(chunk, count: n)
            headerEnd = buffer.range(of: separator, in: from..<buffer.endIndex)
        }
        guard let end = headerEnd, let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { return nil }
        var lines = head.components(separatedBy: "\r\n")
        let parts = lines.removeFirst().split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // Only Content-Length bodies: a chunked one couldn't be told apart from the next request.
        guard headers["transfer-encoding"] == nil else { return nil }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        guard length >= 0, length <= maxBodyBytes else { return nil }

        var body: Data
        let buffered = buffer.endIndex - end.upperBound
        if buffered >= length {
            body = Data(buffer[end.upperBound..<(end.upperBound + length)])
            buffer = Data(buffer[(end.upperBound + length)...])
        } else {
            body = Data()
            body.reserveCapacity(length)
            body.append(buffer[end.upperBound...])
            buffer = Data()
            while body.count < length {
                let n = recv(fd, &chunk, min(chunk.count, length - body.count), 0)
                guard n > 0 else { return nil }
                body.append(chunk, count: n)
            }
        }

        let target = String(parts[1])
        let comps = URLComponents(string: target)
        var query: [String: String] = [:]
        for item in comps?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        let connection = headers["connection"]?.lowercased() ?? ""
        let keepAlive = parts.count >= 3 && parts[2] == "HTTP/1.1" && !connection.contains("close")
        return (Request(method: String(parts[0]), path: comps?.path ?? target, query: query, headers: headers, body: body), keepAlive)
    }

    /// Sends the headers, then the body straight from its own buffer. False when the client is gone.
    private func write(_ r: Response, to fd: Int32, keepAlive: Bool) -> Bool {
        var head = "HTTP/1.1 \(r.status) \(Self.reason(r.status))\r\n"
        var headers = r.headers
        // A 304 has no body, and its Content-Length would describe the cached copy.
        headers["Content-Length"] = r.status == 304 ? nil : String(r.body.count)
        headers["Connection"] = keepAlive ? "keep-alive" : "close"
        headers["X-Content-Type-Options"] = "nosniff"
        headers["Referrer-Policy"] = "no-referrer"
        for (k, v) in headers { head += "\(k): \(v)\r\n" }
        head += "\r\n"
        guard Self.sendAll(Data(head.utf8), to: fd) else { return false }
        return r.status == 304 || r.body.isEmpty || Self.sendAll(r.body, to: fd)
    }

    private static func sendAll(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var sent = 0
            while sent < raw.count {
                #if os(Linux)
                let n = send(fd, base + sent, raw.count - sent, Int32(MSG_NOSIGNAL))
                #else
                let n = send(fd, base + sent, raw.count - sent, 0)
                #endif
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 302: "Found"
        case 304: "Not Modified"
        case 400: "Bad Request"
        case 403: "Forbidden"
        case 404: "Not Found"
        default: "Error"
        }
    }
}
