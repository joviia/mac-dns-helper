import Foundation
import SystemConfiguration

struct NetworkSnapshot: Equatable {
    var services: [String] = []
    var manualDNS: [String] = []     // 选中服务的手动配置，空 = 自动
    var effectiveDNS: [String] = []  // 系统当前实际使用
    var dhcpDNS: [String] = []       // 路由器下发
    var interface = ""
    var ip = ""
    var router = ""
}

enum NetworkReader {
    static func snapshot(service: String) -> NetworkSnapshot {
        var snap = NetworkSnapshot()
        snap.services = CommandRunner.services()
        let manual = CommandRunner.run([DNSCommands.networksetup, "-getdnsservers", service])
        snap.manualDNS = manual.output.split(whereSeparator: \.isNewline).map(String.init)
            .filter(DNSCommands.isValidIP)

        guard let store = SCDynamicStoreCreate(nil, "MacPilot" as CFString, nil, nil) else { return snap }
        func value(_ key: String) -> [String: Any] {
            SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] ?? [:]
        }
        snap.effectiveDNS = value("State:/Network/Global/DNS")["ServerAddresses"] as? [String] ?? []
        let global = value("State:/Network/Global/IPv4")
        snap.interface = global["PrimaryInterface"] as? String ?? ""
        snap.router = global["Router"] as? String ?? ""
        if !snap.interface.isEmpty {
            let v4 = value("State:/Network/Interface/\(snap.interface)/IPv4")
            snap.ip = (v4["Addresses"] as? [String])?.first ?? ""
        }
        if let id = global["PrimaryService"] as? String,
           let data = value("State:/Network/Service/\(id)/DHCP")["Option_6"] as? Data {
            snap.dhcpDNS = Parsers.addresses(data)
        }
        return snap
    }

    static func check(domain: String, preferred: [String]) -> Health {
        guard Parsers.isValidDomain(domain) else { return .unknown }
        let system = Parsers.dscacheutil(
            CommandRunner.run(["/usr/bin/dscacheutil", "-q", "host", "-a", "name", domain], timeout: 6).output)
        var expected: [String] = []
        for server in preferred where DNSCommands.isValidIP(server) {
            expected = query(domain, server: server)
            if !expected.isEmpty { break }
        }
        return Parsers.evaluate(system: system, expected: expected)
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
