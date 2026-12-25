import AppKit
import ServiceManagement
import UserNotifications

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var settings: AppSettings { didSet { settingsChanged(from: oldValue) } }
    @Published private(set) var snapshot = NetworkSnapshot()
    @Published private(set) var health = Health.unknown
    @Published private(set) var logs: [LogEntry]
    @Published private(set) var busy: String?
    @Published private(set) var checking = false
    @Published private(set) var helperStatus = PrivilegedClient.daemon.status
    @Published private(set) var loginItemEnabled = SMAppService.mainApp.status == .enabled
    @Published private(set) var tunnelCount = 0
    @Published private(set) var proxyRunning = false
    @Published var message: String?
    @Published var page = Page.overview

    private let proxy = LocalProxy()
    private var monitor: NetworkMonitor?
    private var timer: Timer?
    private var pendingCheck: Task<Void, Never>?
    private var lastAutoRepair = Date.distantPast

    private init() {
        settings = Storage.loadSettings()
        logs = Storage.loadLogs()
    }

    func start() {
        HotKey.shared.action = { [weak self] in self?.repair() }
        if settings.hotKeyEnabled, !HotKey.shared.setEnabled(true) {
            log(.warning, "快捷键注册失败", "⌃⌥⌘D 可能被其他应用占用")
        }
        monitor = NetworkMonitor { [weak self] in
            Task { @MainActor in self?.scheduleCheck(after: 3) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleCheck(after: 6) }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshServiceStatus() }
        }
        updateTimer()
        proxy.onChange = { [weak self] count in Task { @MainActor in self?.tunnelCount = count } }
        if settings.isolation {
            Task {
                do { try await startProxy() } catch { log(.failure, "连接隔离启动失败", error.localizedDescription) }
            }
        }
        scheduleCheck(after: 0)
    }

    // MARK: - 连接隔离

    private func startProxy() async throws {
        do {
            try await proxy.start(domains: settings.isolationDomains)
            proxyRunning = true
        } catch {
            throw PrivilegedError.failed("本机端口 \(Isolation.port) 无法使用：\(error.localizedDescription)")
        }
    }

    func setIsolation(_ enabled: Bool) {
        guard busy == nil else { return }
        let title = enabled ? "开启连接隔离" : "关闭连接隔离"
        busy = title
        let requested = settings.service
        Task {
            defer { busy = nil }
            do {
                // 先确认转发可用，再改系统代理
                if enabled { try await startProxy() }
                try await PrivilegedClient.perform(enabled ? .isolateOn : .isolateOff, service: "", servers: [])
                snapshot = await Task.detached { NetworkReader.snapshot(service: requested) }.value
                if enabled, !snapshot.isolated {
                    try? await PrivilegedClient.perform(.isolateOff, service: "", servers: [])
                    throw PrivilegedError.failed("当前网络已配置其他代理，为避免冲突没有修改")
                }
                settings.isolation = enabled
                if !enabled { stopProxy() }
                log(.success, title, enabled ? settings.isolationDomains.joined(separator: ", ") : "已恢复直连")
            } catch {
                if enabled, !settings.isolation { stopProxy() }
                log(.failure, "\(title)失败", error.localizedDescription)
                message = "\(title)失败：\(error.localizedDescription)"
            }
        }
    }

    private func stopProxy() {
        proxy.stop()
        proxyRunning = false
    }

    // MARK: - 操作

    func repair() {
        let preferred = settings.preferredDNS
        let keep = settings.keepPreferred && !preferred.isEmpty
        // 没有首选 DNS 时用路由器下发的地址重设；连这个也没有就直接恢复自动
        let servers = preferred.isEmpty ? Array(snapshot.dhcpDNS.prefix(8)) : preferred
        run(keep ? .set : servers.isEmpty ? .reset : .repair, title: "一键修复 DNS", servers: servers,
            success: keep ? "已固定使用 \(preferred.joined(separator: ", ")) 并刷新缓存"
                          : "已重设 DNS、恢复自动获取并刷新缓存",
            requireReachable: keep)
    }

    func flush() {
        run(.flush, title: "清理 DNS 缓存", success: "缓存已刷新")
    }

    func resetToAuto() {
        run(.reset, title: "恢复自动 DNS", success: "已改为使用路由器下发的 DNS")
    }

    func apply(_ profile: DNSProfile) {
        run(.set, title: "切换到 \(profile.name)", servers: profile.servers,
            success: "DNS 已设为 \(profile.servers.joined(separator: ", "))", requireReachable: true)
    }

    private func run(_ op: DNSOperation, title: String, servers: [String] = [],
                     success: String, requireReachable: Bool = false) {
        guard busy == nil else { return }
        busy = title
        pendingCheck?.cancel()
        let requested = settings.service
        let domain = settings.testDomain
        Task {
            defer { busy = nil }
            do {
                let service = await Task.detached { NetworkReader.snapshot(service: requested).service }.value
                if service.isEmpty, op != .flush {
                    throw PrivilegedError.failed("没有找到正在使用的网络，请先连接网络或在设置中指定网络服务")
                }
                // 固定到不可用的 DNS 会直接断网，先确认能响应
                if requireReachable {
                    let reachable = await Task.detached {
                        servers.contains { !NetworkReader.query(domain, server: $0).isEmpty }
                    }.value
                    guard reachable else {
                        throw PrivilegedError.failed("\(servers.joined(separator: ", ")) 没有响应，未做任何修改")
                    }
                }
                try await PrivilegedClient.perform(op, service: service, servers: servers)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await refresh()
                let ok = !health.needsRepair
                let detail = ok ? "\(success)。检测结果：\(health.title)" : "\(success)，但仍异常：\(health.detail)"
                log(ok ? .success : .warning, title, detail)
                notify(ok ? "\(title)完成" : "\(title)已执行，但问题仍在", detail, offerRepair: false)
            } catch PrivilegedError.cancelled {
                log(.warning, title, "已取消授权")
            } catch {
                log(.failure, "\(title)失败", error.localizedDescription)
                notify("\(title)失败", error.localizedDescription, offerRepair: false)
            }
        }
    }

    // MARK: - 检测与守护

    func checkNow() { scheduleCheck(after: 0, alert: false) }

    private func scheduleCheck(after seconds: Double, alert: Bool = true) {
        pendingCheck?.cancel()
        pendingCheck = Task {
            if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
            guard !Task.isCancelled, busy == nil else { return }
            let before = health
            await refresh()
            guard alert, !Task.isCancelled, busy == nil, health.needsRepair else { return }
            handleProblem(isNew: !before.needsRepair)
        }
    }

    private func refresh() async {
        checking = true
        let service = settings.service, domain = settings.testDomain, preferred = settings.preferredDNS
        let snap = await Task.detached { NetworkReader.snapshot(service: service) }.value
        snapshot = snap
        health = await Task.detached {
            NetworkReader.check(domain: domain, preferred: preferred, fallback: snap.dhcpDNS)
        }.value
        checking = false
        refreshServiceStatus()
    }

    private func handleProblem(isNew: Bool) {
        switch settings.guardAction {
        case .off:
            break
        case .repair where PrivilegedClient.isEnabled:
            // 冷却 10 分钟，避免修不好时反复执行
            guard Date().timeIntervalSince(lastAutoRepair) > 600 else { return }
            lastAutoRepair = Date()
            log(.warning, "检测到 DNS 异常，自动修复", health.detail)
            repair()
        case .notify, .repair:
            guard isNew else { return }
            log(.warning, "检测到 DNS 异常", health.detail)
            notify("检测到 DNS 异常", health.detail, offerRepair: true)
        }
    }

    private func updateTimer() {
        timer?.invalidate()
        timer = nil
        guard settings.periodicCheck else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scheduleCheck(after: 0) }
        }
    }

    private func settingsChanged(from old: AppSettings) {
        guard settings != old else { return }
        Storage.save(settings)
        if settings.isolationDomains != old.isolationDomains { proxy.update(domains: settings.isolationDomains) }
        if settings.periodicCheck != old.periodicCheck { updateTimer() }
        if settings.hotKeyEnabled != old.hotKeyEnabled, !HotKey.shared.setEnabled(settings.hotKeyEnabled) {
            message = "快捷键 ⌃⌥⌘D 注册失败，可能被其他应用占用"
        }
        if settings.service != old.service || settings.preferredDNS != old.preferredDNS
            || settings.testDomain != old.testDomain {
            scheduleCheck(after: 0.5, alert: false)
        }
    }

    // MARK: - 系统服务

    func refreshServiceStatus() {
        helperStatus = PrivilegedClient.daemon.status
        loginItemEnabled = SMAppService.mainApp.status == .enabled
    }

    func installHelper() {
        guard PrivilegedClient.isTrustedBuild else {
            message = "此版本没有开发者证书签名，无法使用特权助手。操作时会改用系统授权窗口。"
            return
        }
        // 系统会记住应用路径，从 DMG 或构建目录注册会在移动后失效
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else {
            message = "请先把 MacPilot 拖到「应用程序」文件夹，再从那里打开并安装助手。"
            return
        }
        do {
            try PrivilegedClient.daemon.register()
        } catch {
            if PrivilegedClient.daemon.status != .requiresApproval {
                message = "安装助手失败：\(error.localizedDescription)"
            }
        }
        refreshServiceStatus()
        if helperStatus == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func removeHelper() {
        Task {
            do { try await PrivilegedClient.daemon.unregister() } catch {
                message = "移除助手失败：\(error.localizedDescription)"
            }
            refreshServiceStatus()
        }
    }

    func setLoginItem(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            message = "设置开机启动失败：\(error.localizedDescription)"
        }
        refreshServiceStatus()
    }

    // MARK: - 日志与通知

    func clearLogs() {
        logs = []
        Storage.save(logs)
    }

    private func log(_ level: LogEntry.Level, _ title: String, _ detail: String) {
        logs.insert(LogEntry(level: level, title: title, detail: detail), at: 0)
        logs = Array(logs.prefix(500))
        Storage.save(logs)
    }

    private func notify(_ title: String, _ body: String, offerRepair: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if offerRepair { content.categoryIdentifier = AppDelegate.repairCategory }
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
