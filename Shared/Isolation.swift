import Foundation

/// 「连接隔离」的系统代理配置。地址固定，助手不接受外部传入的 URL。
enum Isolation {
    static let port: UInt16 = 17653
    static let pacURL = "http://127.0.0.1:\(port)/proxy.pac"

    struct ProxyState: Equatable {
        var url = ""
        var enabled = false
        var isOurs: Bool { url == Isolation.pacURL }
    }

    static func parse(_ output: String) -> ProxyState {
        var state = ProxyState()
        for line in output.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("URL: ") {
                let url = String(line.dropFirst(5))
                state.url = url == "(null)" ? "" : url
            } else if line.hasPrefix("Enabled: ") {
                state.enabled = line == "Enabled: Yes"
            }
        }
        return state
    }

    static func state(of service: String) -> ProxyState {
        parse(CommandRunner.run([DNSCommands.networksetup, "-getautoproxyurl", service]).output)
    }

    /// 已有其他代理的网络服务会被跳过，不覆盖用户原有的配置。
    static func commands(enable: Bool) -> [[String]] {
        let tool = DNSCommands.networksetup
        let services = DNSCommands.serviceDevices(CommandRunner.run([tool, "-listnetworkserviceorder"]).output)
            .map(\.name).filter { !$0.hasPrefix("-") }
        return services.flatMap { service -> [[String]] in
            let current = state(of: service)
            guard enable else {
                return current.isOurs && current.enabled ? [[tool, "-setautoproxystate", service, "off"]] : []
            }
            if current.isOurs && current.enabled { return [] }
            guard current.isOurs || current.url.isEmpty, !hasManualProxy(service) else { return [] }
            return [[tool, "-setautoproxyurl", service, pacURL], [tool, "-setautoproxystate", service, "on"]]
        }
    }

    private static func hasManualProxy(_ service: String) -> Bool {
        ["-getwebproxy", "-getsecurewebproxy", "-getsocksfirewallproxy"].contains {
            parse(CommandRunner.run([DNSCommands.networksetup, $0, service]).output).enabled
        }
    }
}

enum CommandPlanner {
    static func plan(_ op: DNSOperation, service: String, servers: [String]) throws -> [[String]] {
        switch op {
        case .isolateOn: return Isolation.commands(enable: true)
        case .isolateOff: return Isolation.commands(enable: false)
        case .flush, .set, .reset, .repair:
            return try DNSCommands.build(op, service: service, servers: servers,
                                         knownServices: CommandRunner.services())
        }
    }
}
