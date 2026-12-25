import Foundation

enum Health: Equatable {
    case unknown
    case healthy
    case polluted(system: [String], expected: [String])
    case systemFailed
    case preferredUnreachable
    case proxied

    var needsRepair: Bool {
        switch self {
        case .polluted, .systemFailed: return true
        default: return false
        }
    }

    var title: String {
        switch self {
        case .unknown: return "尚未检测"
        case .healthy: return "DNS 正常"
        case .polluted: return "解析结果异常"
        case .systemFailed: return "系统无法解析域名"
        case .preferredUnreachable: return "首选 DNS 无响应"
        case .proxied: return "代理正在接管 DNS"
        }
    }

    var detail: String {
        switch self {
        case .unknown: return "点击「重新检测」查看当前状态"
        case .healthy: return "系统解析结果与首选 DNS 一致"
        case .polluted(let system, let expected):
            return "系统得到 \(system.joined(separator: ", "))，首选 DNS 返回 \(expected.joined(separator: ", "))"
        case .systemFailed: return "首选 DNS 可以解析，但系统解析失败"
        case .preferredUnreachable: return "可能不在家里的网络，或 DNS 服务器已离线"
        case .proxied: return "检测到 Fake-IP 地址，此时不判断污染"
        }
    }
}

enum Parsers {
    static func isIPv4(_ text: String) -> Bool {
        var address = in_addr()
        return inet_pton(AF_INET, text, &address) == 1
    }

    /// dig +short 的输出里混有 CNAME，只保留 IPv4。
    static func dig(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map(String.init).filter(isIPv4)
    }

    static func dscacheutil(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("ip_address:") else { return nil }
            let ip = line.dropFirst("ip_address:".count).trimmingCharacters(in: .whitespaces)
            return isIPv4(ip) ? ip : nil
        }
    }

    /// 用户输入：空格、逗号、换行都可分隔。
    static func servers(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: " ,，;；\n\t")).filter { !$0.isEmpty }
    }

    static func isValidDomain(_ text: String) -> Bool {
        text.range(of: "^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$", options: .regularExpression) != nil
    }

    /// DHCP 选项 6：每 4 字节一个 IPv4 地址。
    static func addresses(_ data: Data) -> [String] {
        let bytes = [UInt8](data)
        return (0..<bytes.count / 4).map { index in
            let part: ArraySlice<UInt8> = bytes[(index * 4)..<(index * 4 + 4)]
            return part.map { String($0) }.joined(separator: ".")
        }
    }

    static func evaluate(system: [String], expected: [String]) -> Health {
        if system.contains(where: { $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") }) { return .proxied }
        if expected.isEmpty { return .preferredUnreachable }
        if system.isEmpty { return .systemFailed }
        return Set(system).isDisjoint(with: expected)
            ? .polluted(system: system, expected: expected) : .healthy
    }
}
