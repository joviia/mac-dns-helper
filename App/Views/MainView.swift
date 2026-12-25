import SwiftUI

struct MainView: View {
    enum Page: String, CaseIterable, Identifiable {
        case dns = "DNS", logs = "操作日志", settings = "设置"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .dns: return "network"
            case .logs: return "list.bullet.rectangle"
            case .settings: return "gearshape"
            }
        }
    }

    @EnvironmentObject private var state: AppState
    @State private var page: Page? = .dns

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { Label($0.rawValue, systemImage: $0.icon).tag($0) }
                .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 220)
        } detail: {
            Group {
                switch page ?? .dns {
                case .dns: DNSView()
                case .logs: LogView()
                case .settings: SettingsView()
                }
            }
            .navigationTitle((page ?? .dns).rawValue)
        }
        .frame(minWidth: 680, minHeight: 480)
        .alert("MacPilot", isPresented: Binding(get: { state.message != nil },
                                                set: { if !$0 { state.message = nil } })) {
            Button("好") {}
        } message: { Text(state.message ?? "") }
    }
}

struct DNSView: View {
    @EnvironmentObject private var state: AppState
    @State private var editing: DNSProfile?

    private var statusColor: Color {
        switch state.health {
        case .healthy: return .green
        case .polluted, .systemFailed: return .red
        case .preferredUnreachable, .proxied: return .orange
        case .unknown: return .secondary
        }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: state.health == .healthy ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 30)).foregroundStyle(statusColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.health.title).font(.headline)
                        Text(state.health.detail).font(.callout).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    if state.checking || state.busy != nil { ProgressView().controlSize(.small) }
                }
                HStack {
                    Button { state.repair() } label: { Label("一键修复 DNS", systemImage: "bolt.fill") }
                        .buttonStyle(.borderedProminent)
                    Button("清理缓存") { state.flush() }
                    Button("恢复自动") { state.resetToAuto() }
                    Spacer()
                    Button("重新检测") { state.checkNow() }.disabled(state.checking)
                }
                .disabled(state.busy != nil)
            }
            Section("连接隔离") {
                Toggle(isOn: Binding(get: { state.settings.isolation }, set: { state.setIsolation($0) })) {
                    Text("修复 GitHub 的 Fastly unknown domain 报错")
                    Text("让指定域名各用独立连接。只在本机转发，不解密内容。")
                }
                .disabled(state.busy != nil)
                if state.settings.isolation {
                    LabeledContent("状态") {
                        if state.proxyRunning && state.snapshot.isolated {
                            Text("运行中，已转发 \(state.tunnelCount) 个连接").foregroundStyle(.green)
                        } else {
                            HStack {
                                Text("未在当前网络生效").foregroundStyle(.orange)
                                Button("重试") { state.setIsolation(true) }.disabled(state.busy != nil)
                            }
                        }
                    }
                }
            }
            Section("当前网络") {
                row("系统实际使用", state.snapshot.effectiveDNS)
                row("\(state.snapshot.service.isEmpty ? "网络服务" : state.snapshot.service) 手动配置", state.snapshot.manualDNS, empty: "自动")
                row("路由器下发", state.snapshot.dhcpDNS)
                row("本机 IP", [state.snapshot.ip])
                row("网关", [state.snapshot.router])
                row("网络接口", [state.snapshot.interface])
            }
            Section {
                ForEach(state.settings.profiles) { profile in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(profile.name)
                            Text(profile.servers.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if state.snapshot.manualDNS == profile.servers {
                            Label("使用中", systemImage: "checkmark").foregroundStyle(.green).font(.callout)
                        } else {
                            Button("应用") { state.apply(profile) }.disabled(state.busy != nil)
                        }
                        Button { editing = profile } label: { Image(systemName: "pencil") }
                            .buttonStyle(.borderless).help("编辑")
                        Button { state.settings.profiles.removeAll { $0.id == profile.id } } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless).help("删除")
                    }
                }
            } header: {
                HStack {
                    Text("DNS 方案")
                    Spacer()
                    Button { editing = DNSProfile(name: "", servers: []) } label: { Label("新增", systemImage: "plus") }
                        .buttonStyle(.borderless)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { ProfileEditor(profile: $0) }
    }

    private func row(_ title: String, _ values: [String], empty: String = "—") -> some View {
        let text = values.filter { !$0.isEmpty }.joined(separator: ", ")
        return LabeledContent(title) { Text(text.isEmpty ? empty : text).monospacedDigit().textSelection(.enabled) }
    }
}

struct ProfileEditor: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    let profile: DNSProfile
    @State private var name: String
    @State private var servers: String

    init(profile: DNSProfile) {
        self.profile = profile
        _name = State(initialValue: profile.name)
        _servers = State(initialValue: profile.servers.joined(separator: ", "))
    }

    private var parsed: [String] { Parsers.servers(servers) }
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !parsed.isEmpty && parsed.count <= 8
            && parsed.allSatisfy(DNSCommands.isValidIP)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("名称", text: $name)
                TextField("DNS 地址", text: $servers, prompt: Text("多个地址用逗号分隔"))
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.keyboardShortcut(.defaultAction).disabled(!valid)
            }
            .padding()
        }
        .frame(width: 400, height: 190)
    }

    private func save() {
        let updated = DNSProfile(id: profile.id, name: name.trimmingCharacters(in: .whitespaces), servers: parsed)
        if let index = state.settings.profiles.firstIndex(where: { $0.id == profile.id }) {
            state.settings.profiles[index] = updated
        } else {
            state.settings.profiles.append(updated)
        }
        dismiss()
    }
}

struct LogView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            if state.logs.isEmpty {
                Text("还没有操作记录").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(state.logs) { entry in
                    HStack(alignment: .top) {
                        Image(systemName: icon(entry.level)).foregroundStyle(color(entry.level))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title)
                            Text(entry.detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        Text(entry.date.formatted(date: .numeric, time: .standard))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
                HStack {
                    Spacer()
                    Button("清空日志") { state.clearLogs() }
                }
                .padding(10)
            }
        }
    }

    private func icon(_ level: LogEntry.Level) -> String {
        switch level {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.circle.fill"
        }
    }

    private func color(_ level: LogEntry.Level) -> Color {
        switch level {
        case .success: return .green
        case .warning: return .orange
        case .failure: return .red
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @State private var dns = ""
    @State private var domain = ""
    @State private var isolated = ""

    private var services: [String] {
        let known = state.snapshot.services
        let current = state.settings.service
        return current.isEmpty || known.contains(current) ? known : known + [current]
    }
    private var parsedDNS: [String] { Parsers.servers(dns) }
    private var isolatedDomains: [String] { Parsers.servers(isolated.lowercased()) }
    private var canSave: Bool {
        parsedDNS.count <= 8 && parsedDNS.allSatisfy(DNSCommands.isValidIP)
            && Parsers.isValidDomain(domain)
            && (parsedDNS != state.settings.preferredDNS || domain != state.settings.testDomain)
    }

    var body: some View {
        Form {
            Section("免密码执行") {
                LabeledContent("特权助手") {
                    HStack {
                        switch state.helperStatus {
                        case .enabled:
                            Label("已启用", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            Button("移除") { state.removeHelper() }
                        case .requiresApproval:
                            Text("等待批准").foregroundStyle(.orange)
                            Button("打开系统设置") { state.installHelper() }
                        default:
                            Text("未安装").foregroundStyle(.secondary)
                            Button("安装") { state.installHelper() }
                        }
                    }
                }
                Text("安装后需在系统设置的「登录项与扩展」中允许一次。未安装时，每次操作会弹出系统授权窗口。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("修复") {
                Picker("网络服务", selection: $state.settings.service) {
                    Text("自动选择").tag("")
                    ForEach(services, id: \.self) { Text($0).tag($0) }
                }
                Picker("修复完成后", selection: $state.settings.keepPreferred) {
                    Text("恢复自动获取").tag(false)
                    Text("固定使用首选 DNS").tag(true)
                }
                .disabled(state.settings.preferredDNS.isEmpty)
                TextField("首选 DNS", text: $dns, prompt: Text("留空则使用路由器下发的 DNS"))
                TextField("检测域名", text: $domain)
                HStack {
                    Text("填写首选 DNS 后，会用检测域名对比解析结果，请选 IP 固定的域名。").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("保存") {
                        state.settings.preferredDNS = parsedDNS
                        state.settings.testDomain = domain
                    }
                    .disabled(!canSave)
                }
            }
            Section("守护") {
                Picker("发现异常时", selection: $state.settings.guardAction) {
                    ForEach(GuardAction.allCases) { Text($0.title).tag($0) }
                }
                Toggle("每 5 分钟检测一次", isOn: $state.settings.periodicCheck)
                Text("网络变化、VPN 断开和唤醒后会检测。自动修复需要先启用特权助手，否则只提醒。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("连接隔离") {
                TextField("域名", text: $isolated)
                HStack {
                    Text("包含子域名，多个用逗号分隔。修改后重启浏览器生效；MacPilot 退出后浏览器会改为直连。")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("保存") { state.settings.isolationDomains = isolatedDomains }
                        .disabled(isolatedDomains.isEmpty || !isolatedDomains.allSatisfy(Parsers.isValidDomain)
                                  || isolatedDomains == state.settings.isolationDomains)
                }
            }
            Section("通用") {
                Toggle("全局快捷键 ⌃⌥⌘D 一键修复", isOn: $state.settings.hotKeyEnabled)
                Toggle("登录时自动启动", isOn: Binding(get: { state.loginItemEnabled },
                                                set: { state.setLoginItem($0) }))
            }
        }
        .formStyle(.grouped)
        .onAppear {
            dns = state.settings.preferredDNS.joined(separator: ", ")
            domain = state.settings.testDomain
            isolated = state.settings.isolationDomains.joined(separator: ", ")
            state.refreshServiceStatus()
        }
    }
}
