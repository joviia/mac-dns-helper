import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @State private var dns = ""
    @State private var domain = ""

    private var services: [String] {
        let known = state.snapshot.services
        let current = state.settings.service
        return current.isEmpty || known.contains(current) ? known : known + [current]
    }
    private var parsedDNS: [String] { Parsers.servers(dns) }
    private var problem: String? {
        if let bad = parsedDNS.first(where: { !DNSCommands.isValidIP($0) }) { return "「\(bad)」不是有效的 IP 地址" }
        if parsedDNS.count > 8 { return "首选 DNS 最多填写 8 个地址" }
        return Parsers.isValidDomain(domain) ? nil : "检测域名格式不正确"
    }
    private var changed: Bool { parsedDNS != state.settings.preferredDNS || domain != state.settings.testDomain }

    var body: some View {
        Form {
            Section("通用") {
                Toggle("登录时自动启动", isOn: Binding(get: { state.loginItemEnabled },
                                                set: { state.setLoginItem($0) }))
                Toggle(isOn: $state.settings.hotKeyEnabled) {
                    Text("全局快捷键")
                    Text("在任意应用中按 ⌃⌥⌘D 一键修复 DNS")
                }
            }
            Section("免密码执行") {
                LabeledContent {
                    switch state.helperStatus {
                    case .enabled:
                        Label("已启用", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Button("移除") { state.removeHelper() }
                    case .requiresApproval:
                        Text("等待批准").foregroundStyle(.orange)
                        Button("打开系统设置") { state.installHelper() }
                    default:
                        Button("安装") { state.installHelper() }
                    }
                } label: {
                    Text("特权助手")
                    Text("安装后在系统设置的「登录项与扩展」中允许一次，之后不再输入密码")
                }
            }
            Section("异常检测") {
                Picker("发现异常时", selection: $state.settings.guardAction) {
                    ForEach(GuardAction.allCases) { Text($0.title).tag($0) }
                }
                Toggle(isOn: $state.settings.periodicCheck) {
                    Text("每 5 分钟检测一次")
                    Text("网络变化、VPN 断开和唤醒后始终会检测")
                }
                if state.settings.guardAction == .repair, state.helperStatus != .enabled {
                    Label("自动修复需要先启用特权助手，目前只会提醒", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange)
                }
            }
            Section {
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
                if changed {
                    HStack {
                        Text(problem ?? "有未保存的修改").font(.callout)
                            .foregroundStyle(problem == nil ? Color.secondary : Color.red)
                        Spacer()
                        Button("放弃") { load() }
                        Button("保存") {
                            state.settings.preferredDNS = parsedDNS
                            state.settings.testDomain = domain
                        }
                        .buttonStyle(.borderedProminent).disabled(problem != nil)
                    }
                }
            } header: {
                Text("高级修复选项")
            } footer: {
                Text("默认设置适合大多数情况。填写首选 DNS 后会对比解析结果，请选择 IP 固定的检测域名。")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("关于") {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MacPilot").font(.headline)
                        Text("版本 \(AppInfo.version)").foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    Link("查看新版本", destination: AppInfo.releases)
                    Link("源代码", destination: AppInfo.repository)
                    Link("反馈问题", destination: AppInfo.issues)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            load()
            state.refreshServiceStatus()
        }
    }

    private func load() {
        dns = state.settings.preferredDNS.joined(separator: ", ")
        domain = state.settings.testDomain
    }
}
