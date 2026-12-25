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
        case .preferredUnreachable: return "DNS 服务器无响应"
        case .proxied: return "代理正在接管 DNS"
        }
    }

    var detail: String {
        switch self {
        case .unknown: return "点击「重新检测」查看当前状态"
        case .healthy: return "系统可以正常解析域名"
        case .polluted(let system, let expected):
            return "系统得到 \(system.joined(separator: ", "))，首选 DNS 返回 \(expected.joined(separator: ", "))"
        case .systemFailed: return "DNS 服务器可以解析，但系统解析失败"
        case .preferredUnreachable: return "可能已断网、切换了网络，或 DNS 服务器已离线"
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

    /// 解析 networksetup -listnetworkserviceorder，返回有对应网卡的服务。
    static func serviceDevices(_ output: String) -> [(name: String, device: String)] {
        var result: [(name: String, device: String)] = []
        var name = ""
        for line in output.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("(Hardware Port:") {
                guard let range = line.range(of: "Device: ", options: .backwards) else { continue }
                let device = String(line[range.upperBound...].dropLast())
                if !name.isEmpty, !device.isEmpty { result.append((name, device)) }
                name = ""
            } else if let range = line.range(of: "^\\([0-9]+\\) ", options: .regularExpression) {
                name = String(line[range.upperBound...])
            } else {
                name = "" // 已停用的服务以 (*) 开头
            }
        }
        return result
    }

    /// compare 为 false 时没有可信的参照，只判断系统能否解析。
    static func evaluate(system: [String], expected: [String], compare: Bool = true) -> Health {
        if system.contains(where: { $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") }) { return .proxied }
        if !compare, !system.isEmpty { return .healthy }
        if expected.isEmpty { return .preferredUnreachable }
        if system.isEmpty { return .systemFailed }
        return Set(system).isDisjoint(with: expected)
            ? .polluted(system: system, expected: expected) : .healthy
    }
}
