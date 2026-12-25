import Foundation

/// 特权助手只接受这几种操作，不提供任意命令入口。
enum DNSOperation: String {
    case flush   // 仅刷新缓存
    case set     // 设置指定 DNS + 刷新
    case reset   // 恢复自动 DNS + 刷新
    case repair  // 设置 → 刷新 → 恢复自动 → 刷新
}

enum DNSCommandError: LocalizedError, Equatable {
    case invalidService(String)
    case invalidServer(String)
    case emptyServers

    var errorDescription: String? {
        switch self {
        case .invalidService(let name): return "网络服务不存在：\(name)"
        case .invalidServer(let ip): return "不是有效的 IP 地址：\(ip)"
        case .emptyServers: return "没有填写 DNS 地址"
        }
    }
}

enum DNSCommands {
    static let networksetup = "/usr/sbin/networksetup"

    static func isValidIP(_ text: String) -> Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, text, &v4) == 1 || inet_pton(AF_INET6, text, &v6) == 1
    }

    static func parseServices(_ output: String) -> [String] {
        output.split(separator: "\n").map(String.init)
            .filter { !$0.hasPrefix("An asterisk") && !$0.hasPrefix("*") && !$0.isEmpty }
    }

    /// 校验参数并生成要执行的命令（可执行文件 + 参数数组，不经过 shell）。
    static func build(_ op: DNSOperation, service: String, servers: [String],
                      knownServices: [String]) throws -> [[String]] {
        let flush = [["/usr/bin/dscacheutil", "-flushcache"],
                     ["/usr/bin/killall", "-HUP", "mDNSResponder"]]
        if op == .flush { return flush }

        guard knownServices.contains(service), !service.hasPrefix("-") else {
            throw DNSCommandError.invalidService(service)
        }
        let reset = [[networksetup, "-setdnsservers", service, "empty"]] + flush
        if op == .reset { return reset }

        guard !servers.isEmpty, servers.count <= 8 else { throw DNSCommandError.emptyServers }
        for server in servers where !isValidIP(server) {
            throw DNSCommandError.invalidServer(server)
        }
        let set = [[networksetup, "-setdnsservers", service] + servers] + flush
        return op == .set ? set : set + reset
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 未安装助手时交给系统授权弹窗执行的脚本；某步失败也继续，最后返回失败状态。
    static func shellScript(_ commands: [[String]]) -> String {
        "rc=0; " + commands.map { $0.map(shellQuote).joined(separator: " ") + " || rc=1; " }.joined() + "exit $rc"
    }
}
