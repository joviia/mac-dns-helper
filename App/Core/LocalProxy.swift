import Foundation
import Network

/// 只监听本机的 HTTPS 转发，不解密内容。
/// 浏览器经代理访问时，每个域名各用一条隧道，不会因为 IP 相同、证书互相覆盖而复用到错误的连接。
final class LocalProxy: @unchecked Sendable {
    static let defaultDomains = ["github.com", "githubusercontent.com", "githubassets.com", "github.io"]

    private let queue = DispatchQueue(label: "com.zhouwei.macpilot.proxy")
    private var listener: NWListener?
    private var domains: [String] = []
    private var active = 0
    /// 当前打开的连接数变化时回调。
    var onChange: ((Int) -> Void)?
    private let resolver: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 16
        return queue
    }()

    static func matches(_ host: String, _ domains: [String]) -> Bool {
        let host = host.lowercased()
        guard !DNSCommands.isValidIP(host) else { return false }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// 转发不可用时浏览器会自动改为直连。
    static func pac(domains: [String], port: UInt16) -> String {
        let list = domains.filter(Parsers.isValidDomain).map { "\"\($0)\"" }.joined(separator: ",")
        return """
        function FindProxyForURL(url, host) {
          var d = [\(list)];
          host = host.toLowerCase();
          if (/^[0-9.]+$/.test(host) || host.indexOf(":") >= 0) return "DIRECT";
          if (url.substring(0, 6) == "https:")
            for (var i = 0; i < d.length; i++)
              if (host == d[i] || dnsDomainIs(host, "." + d[i])) return "PROXY 127.0.0.1:\(port); DIRECT";
          return "DIRECT";
        }
        """
    }

    func update(domains: [String]) {
        queue.async { self.domains = domains.map { $0.lowercased() } }
    }

    func start(domains: [String], port: UInt16 = Isolation.port) async throws {
        update(domains: domains)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                if self.listener != nil { return continuation.resume() }
                do {
                    let parameters = NWParameters.tcp
                    parameters.allowLocalEndpointReuse = true
                    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
                    let listener = try NWListener(using: parameters)
                    var pending: CheckedContinuation<Void, Error>? = continuation
                    listener.stateUpdateHandler = { [weak self, weak listener] state in
                        switch state {
                        case .ready:
                            pending?.resume()
                            pending = nil
                        case .failed(let error), .waiting(let error):
                            listener?.cancel()
                            if self?.listener === listener { self?.listener = nil }
                            pending?.resume(throwing: error)
                            pending = nil
                        default: break
                        }
                    }
                    listener.newConnectionHandler = { [weak self] in self?.accept($0, port: port) }
                    self.listener = listener
                    listener.start(queue: self.queue)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
        }
    }

    // MARK: - 以下都在 queue 上执行

    private func accept(_ client: NWConnection, port: UInt16) {
        client.start(queue: queue)
        let timeout = DispatchWorkItem { client.cancel() }
        queue.asyncAfter(deadline: .now() + 10, execute: timeout)
        readHeader(client, Data()) { [weak self] header, rest in
            timeout.cancel()
            self?.handle(client, header: header, rest: rest, port: port)
        }
    }

    private func readHeader(_ client: NWConnection, _ buffer: Data, done: @escaping (String, Data) -> Void) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, complete, error in
            let all = buffer + (data ?? Data())
            if let end = all.range(of: Data("\r\n\r\n".utf8)) {
                done(String(decoding: all[..<end.lowerBound], as: UTF8.self), Data(all[end.upperBound...]))
            } else if complete || error != nil || all.count > 32768 {
                client.cancel()
            } else {
                self?.readHeader(client, all, done: done)
            }
        }
    }

    private func handle(_ client: NWConnection, header: String, rest: Data, port: UInt16) {
        let parts = (header.components(separatedBy: "\r\n").first ?? "").components(separatedBy: " ")
        guard parts.count == 3 else { return reply(client, "400 Bad Request") }
        if parts[0] == "GET", parts[1].components(separatedBy: "?")[0] == "/proxy.pac" {
            return reply(client, "200 OK", type: "application/x-ns-proxy-autoconfig",
                         body: Self.pac(domains: domains, port: port))
        }
        // 只转发列表内域名的 443 端口，避免成为通用代理
        let target = parts[1].components(separatedBy: ":")
        guard parts[0] == "CONNECT", target.count == 2, target[1] == "443",
              Self.matches(target[0], domains) else { return reply(client, "403 Forbidden") }
        connect(client, host: target[0], rest: rest)
    }

    private func reply(_ client: NWConnection, _ status: String, type: String = "text/plain", body: String = "") {
        let text = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.utf8.count)\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\n\r\n\(body)"
        client.send(content: Data(text.utf8), contentContext: .finalMessage, isComplete: true,
                    completion: .contentProcessed { _ in client.cancel() })
    }

    /// 自己解析域名再按 IP 连接。若把域名交给系统，解析失败时系统会改走代理，
    /// 也就是连回自己，形成循环。PAC 对 IP 一律返回直连，所以按 IP 连接不会绕回来。
    private func connect(_ client: NWConnection, host: String, rest: Data) {
        let attempt = Attempt()
        let timeout = DispatchWorkItem { [weak self] in
            guard !attempt.done else { return }
            attempt.done = true
            attempt.upstream?.cancel()
            self?.reply(client, "504 Gateway Timeout")
        }
        queue.asyncAfter(deadline: .now() + 25, execute: timeout)
        resolver.addOperation { [weak self] in
            let addresses = Self.resolve(host)
            self?.queue.async {
                self?.dial(client, addresses[...], rest: rest, attempt: attempt, timeout: timeout)
            }
        }
    }

    private final class Attempt {
        var done = false
        var upstream: NWConnection?
    }

    static func resolve(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var result: [String] = []
        var next = list
        while let item = next {
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(item.pointee.ai_addr, item.pointee.ai_addrlen, &name, socklen_t(name.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: name)
                if !result.contains(ip) { result.append(ip) }
            }
            next = item.pointee.ai_next
        }
        return result
    }

    /// 依次尝试各个地址。
    private func dial(_ client: NWConnection, _ addresses: ArraySlice<String>, rest: Data,
                      attempt: Attempt, timeout: DispatchWorkItem) {
        guard !attempt.done else { return }
        guard let address = addresses.first else {
            attempt.done = true
            timeout.cancel()
            return reply(client, "502 Bad Gateway")
        }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 10
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 60
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.preferNoProxies = true
        let upstream = NWConnection(host: NWEndpoint.Host(address), port: 443, using: parameters)
        attempt.upstream = upstream
        var tunnel: Tunnel?
        var abandoned = false
        upstream.stateUpdateHandler = { [weak self] state in
            guard let self, !abandoned else { return }
            switch state {
            case .ready where !attempt.done:
                attempt.done = true
                timeout.cancel()
                self.active += 1
                self.onChange?(self.active)
                client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8),
                            completion: .contentProcessed { _ in })
                if !rest.isEmpty { upstream.send(content: rest, completion: .contentProcessed { _ in }) }
                let new = Tunnel(client, upstream) { [weak self] in
                    guard let self else { return }
                    self.active -= 1
                    self.onChange?(self.active)
                }
                tunnel = new
                new.pump(from: client, to: upstream)
                new.pump(from: upstream, to: client)
            case .failed, .waiting:
                if let tunnel {
                    tunnel.close()
                } else if !attempt.done {
                    abandoned = true
                    upstream.cancel()
                    self.dial(client, addresses.dropFirst(), rest: rest, attempt: attempt, timeout: timeout)
                }
            case .cancelled:
                tunnel = nil
            default: break
            }
        }
        upstream.start(queue: queue)
    }

    private final class Tunnel {
        private let a: NWConnection, b: NWConnection
        private var finished = 0
        private var onClose: (() -> Void)?
        init(_ a: NWConnection, _ b: NWConnection, onClose: @escaping () -> Void) {
            (self.a, self.b, self.onClose) = (a, b, onClose)
        }

        func close() {
            a.cancel()
            b.cancel()
            onClose?()
            onClose = nil
        }

        /// 等上一段发完再读下一段，自带背压。
        func pump(from source: NWConnection, to sink: NWConnection) {
            source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, error in
                if error != nil { return self.close() }
                sink.send(content: data, contentContext: complete ? .finalMessage : .defaultMessage,
                          isComplete: complete, completion: .contentProcessed { error in
                    if error != nil { return self.close() }
                    if complete {
                        self.finished += 1
                        if self.finished == 2 { self.close() }
                    } else {
                        self.pump(from: source, to: sink)
                    }
                })
            }
        }
    }
}
