import Foundation

struct DNSProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var servers: [String]
}

enum GuardAction: String, Codable, CaseIterable, Identifiable {
    case off, notify, repair
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "关闭"
        case .notify: return "提醒我"
        case .repair: return "自动修复"
        }
    }
}

struct AppSettings: Codable, Equatable {
    /// 空字符串 = 自动选择当前正在使用的网络服务
    var service = ""
    /// 空 = 使用路由器下发的 DNS
    var preferredDNS: [String] = []
    /// false：修复后恢复自动；true：修复后固定使用首选 DNS（需先填写首选 DNS）
    var keepPreferred = false
    var testDomain = "dns.google"
    var guardAction = GuardAction.notify
    var periodicCheck = false
    var hotKeyEnabled = true
    var isolation = false
    var isolationDomains = LocalProxy.defaultDomains
    var profiles = [
        DNSProfile(name: "阿里 DNS", servers: ["223.5.5.5", "223.6.6.6"]),
        DNSProfile(name: "Cloudflare", servers: ["1.1.1.1", "1.0.0.1"]),
        DNSProfile(name: "Google", servers: ["8.8.8.8", "8.8.4.4"]),
    ]
}

struct LogEntry: Codable, Identifiable {
    enum Level: String, Codable { case success, warning, failure }
    var id = UUID()
    var date = Date()
    var level: Level
    var title: String
    var detail: String
}

enum Storage {
    private static let settingsKey = "settings"
    private static var logURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacPilot/log.json")
    }

    static func loadSettings() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsKey) else { return AppSettings() }
        return decodeSettings(data)
    }

    /// 旧版本保存的设置缺少新字段，用默认值补齐，避免升级后全部重置。
    static func decodeSettings(_ data: Data) -> AppSettings {
        guard let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let base = try? JSONEncoder().encode(AppSettings()),
              let defaults = (try? JSONSerialization.jsonObject(with: base)) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: defaults.merging(saved) { $1 }),
              let value = try? JSONDecoder().decode(AppSettings.self, from: merged) else { return AppSettings() }
        return value
    }

    static func save(_ settings: AppSettings) {
        UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: settingsKey)
    }

    static func loadLogs() -> [LogEntry] {
        guard let data = try? Data(contentsOf: logURL) else { return [] }
        return (try? JSONDecoder().decode([LogEntry].self, from: data)) ?? []
    }

    static func save(_ logs: [LogEntry]) {
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? JSONEncoder().encode(logs).write(to: logURL, options: .atomic)
    }
}
