import Foundation
import Network

/// 只监听本机的 HTTPS 转发，不解密内容。
/// 浏览器经代理访问时，每个域名各用一条隧道，不会因为 IP 相同、证书互相覆盖而复用到错误的连接。
final class LocalProxy: @unchecked Sendable {
    static let defaultDomains = ["github.com", "githubusercontent.com", "githubassets.com", "github.io"]

    private let queue = DispatchQueue(label: "com.zhouwei.macpilot.proxy")
    private var listener: NWListener?
    private var domains: [String] = []
    private var tunnels = 0
    var onTunnel: ((Int) -> Void)?

    static func matches(_ host: String, _ domains: [String]) -> Bool {
        let host = host.lowercased()
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// 转发不可用时浏览器会自动改为直连。
    static func pac(domains: [String], port: UInt16) -> String {
        let list = domains.filter(Parsers.isValidDomain).map { "\"\($0)\"" }.joined(separator: ",")
        return """
        function FindProxyForURL(url, host) {
          var d = [\(list)];
          host = host.toLowerCase();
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

    private func connect(_ client: NWConnection, host: String, rest: Data) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 20
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 60
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.preferNoProxies = true // 避免又绕回自己
        let upstream = NWConnection(host: NWEndpoint.Host(host), port: 443, using: parameters)
        var opened = false
        let timeout = DispatchWorkItem { [weak self] in
            guard !opened else { return }
            opened = true
            upstream.cancel()
            self?.reply(client, "504 Gateway Timeout")
        }
        queue.asyncAfter(deadline: .now() + 25, execute: timeout)
        upstream.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready where !opened:
                opened = true
                timeout.cancel()
                self.tunnels += 1
                self.onTunnel?(self.tunnels)
                client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8),
                            completion: .contentProcessed { _ in })
                if !rest.isEmpty { upstream.send(content: rest, completion: .contentProcessed { _ in }) }
                let tunnel = Tunnel(client, upstream)
                tunnel.pump(from: client, to: upstream)
                tunnel.pump(from: upstream, to: client)
            case .failed:
                timeout.cancel()
                if opened { client.cancel() } else {
                    opened = true
                    self.reply(client, "502 Bad Gateway")
                }
                upstream.cancel()
            default: break
            }
        }
        upstream.start(queue: queue)
    }

    private final class Tunnel {
        private let a: NWConnection, b: NWConnection
        private var finished = 0
        init(_ a: NWConnection, _ b: NWConnection) { (self.a, self.b) = (a, b) }

        private func close() {
            a.cancel()
            b.cancel()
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
