import Foundation
import SystemConfiguration

struct NetworkSnapshot: Equatable {
    var service = ""                 // 实际操作的网络服务
    var services: [String] = []
    var manualDNS: [String] = []     // 选中服务的手动配置，空 = 自动
    var effectiveDNS: [String] = []  // 系统当前实际使用
    var dhcpDNS: [String] = []       // 路由器下发
    var isolated = false             // 该服务的自动代理是否指向本应用
    var interface = ""
    var ip = ""
    var router = ""
}

enum NetworkReader {
    /// service 为空时自动选择：优先当前主网卡；VPN 接管时取第一个有 IP 的物理网卡。
    static func snapshot(service requested: String) -> NetworkSnapshot {
        var snap = NetworkSnapshot()
        let store = SCDynamicStoreCreate(nil, "MacPilot" as CFString, nil, nil)
        func value(_ key: String) -> [String: Any] {
            guard let store else { return [:] }
            return SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] ?? [:]
        }
        let global = value("State:/Network/Global/IPv4")
        snap.interface = global["PrimaryInterface"] as? String ?? ""
        snap.router = global["Router"] as? String ?? ""

        let devices = DNSCommands.serviceDevices(
            CommandRunner.run([DNSCommands.networksetup, "-listnetworkserviceorder"]).output)
        let automatic = devices.first { $0.device == snap.interface }
            ?? devices.first { !value("State:/Network/Interface/\($0.device)/IPv4").isEmpty }
        let service = requested.isEmpty ? automatic?.name ?? "" : requested
        snap.service = service
        snap.services = CommandRunner.services()
        if !service.isEmpty {
            let proxy = Isolation.state(of: service)
            snap.isolated = proxy.isOurs && proxy.enabled
            let manual = CommandRunner.run([DNSCommands.networksetup, "-getdnsservers", service])
            snap.manualDNS = manual.output.split(whereSeparator: \.isNewline).map(String.init)
                .filter(DNSCommands.isValidIP)
        }
        snap.effectiveDNS = value("State:/Network/Global/DNS")["ServerAddresses"] as? [String] ?? []
        if !snap.interface.isEmpty {
            let v4 = value("State:/Network/Interface/\(snap.interface)/IPv4")
            snap.ip = (v4["Addresses"] as? [String])?.first ?? ""
        }
        if let store, let device = devices.first(where: { $0.name == service })?.device {
            let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPv4" as CFString) as? [String] ?? []
            for key in keys where value(key)["InterfaceName"] as? String == device {
                if let data = value(key.replacingOccurrences(of: "/IPv4", with: "/DHCP"))["Option_6"] as? Data {
                    snap.dhcpDNS = Parsers.addresses(data)
                }
            }
        }
        return snap
    }

    /// 填了首选 DNS 才比较结果是否一致；否则路由器 DNS 只用来区分「系统故障」和「断网」。
    static func check(domain: String, preferred: [String], fallback: [String]) -> Health {
        guard Parsers.isValidDomain(domain) else { return .unknown }
        let system = Parsers.dscacheutil(
            CommandRunner.run(["/usr/bin/dscacheutil", "-q", "host", "-a", "name", domain], timeout: 6).output)
        var expected: [String] = []
        for server in preferred.isEmpty ? fallback : preferred where DNSCommands.isValidIP(server) {
            expected = query(domain, server: server)
            if !expected.isEmpty { break }
        }
        return Parsers.evaluate(system: system, expected: expected, compare: !preferred.isEmpty)
    }

    static func query(_ domain: String, server: String) -> [String] {
        Parsers.dig(CommandRunner.run(
            ["/usr/bin/dig", "+short", "+time=2", "+tries=1", "@\(server)", domain, "A"], timeout: 4).output)
    }
}

/// 网络、VPN、DNS 任一变化时回调。
final class NetworkMonitor {
    private var store: SCDynamicStore?
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                            retain: nil, release: nil, copyDescription: nil)
        store = SCDynamicStoreCreate(nil, "MacPilotMonitor" as CFString, { _, _, info in
            guard let info else { return }
            Unmanaged<NetworkMonitor>.fromOpaque(info).takeUnretainedValue().onChange()
        }, &context)
        guard let store else { return }
        let keys = ["State:/Network/Global/DNS", "State:/Network/Global/IPv4"] as CFArray
        SCDynamicStoreSetNotificationKeys(store, keys, nil)
        SCDynamicStoreSetDispatchQueue(store, .main)
    }

    deinit {
        if let store { SCDynamicStoreSetDispatchQueue(store, nil) }
    }
}
