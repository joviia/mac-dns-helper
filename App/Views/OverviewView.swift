import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var state: AppState

    private var appearance: (icon: String, color: Color) {
        switch state.health {
        case .healthy: return ("checkmark.circle.fill", .green)
        case .polluted, .systemFailed: return ("xmark.circle.fill", .red)
        case .preferredUnreachable: return ("exclamationmark.triangle.fill", .orange)
        case .proxied: return ("info.circle.fill", .blue)
        case .unknown: return ("questionmark.circle.fill", .secondary)
        }
    }
    private var firstCheck: Bool { state.checking && state.health == .unknown }
    private var title: String { state.busy.map { "正在\($0)…" } ?? (firstCheck ? "正在检测…" : state.health.title) }
    private var detail: String {
        state.busy != nil ? "请稍候，完成后会自动重新检测" : firstCheck ? "正在检查系统能否正常解析域名" : state.health.detail
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Group {
                        if state.busy != nil || firstCheck {
                            ProgressView()
                        } else {
                            Image(systemName: appearance.icon).font(.system(size: 38)).foregroundStyle(appearance.color)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.title2.weight(.semibold))
                        Text(detail).foregroundStyle(.secondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if state.checking, state.busy == nil, !firstCheck { ProgressView().controlSize(.small) }
                }
                .padding(.vertical, 6)
                HStack(spacing: 10) {
                    Button { state.repair() } label: {
                        Label("一键修复 DNS", systemImage: "bolt.fill").padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .help("重设 DNS 并刷新缓存，按设置恢复自动获取或固定首选 DNS")
                    Button("清理缓存") { state.flush() }.help("只刷新 DNS 缓存，不修改配置")
                    Button("恢复自动") { state.resetToAuto() }.help("改为使用路由器下发的 DNS")
                    Spacer()
                    if state.settings.hotKeyEnabled {
                        Text("⌃⌥⌘D").font(.callout).foregroundStyle(.secondary).help("一键修复的全局快捷键")
                    }
                }
                .controlSize(.large)
                .disabled(state.busy != nil)
            }

            if PrivilegedClient.isTrustedBuild, state.helperStatus != .enabled {
                Section {
                    HStack {
                        StatusLabel(icon: "key.fill", color: .orange, title: "每次操作都需要输入密码",
                                    detail: "安装特权助手后，只需在系统设置中允许一次。")
                        Spacer()
                        Button("前往设置") { state.page = .settings }
                    }
                }
            }

            Section("当前网络") {
                row("正在使用的 DNS", state.snapshot.effectiveDNS)
                LabeledContent("DNS 来源") {
                    Text(state.snapshot.service.isEmpty ? "—" : state.snapshot.manualDNS.isEmpty ? "自动获取" : "手动设置")
                }
                LabeledContent("连接隔离") {
                    HStack {
                        Text(state.isolationTitle).foregroundStyle(state.isolationColor)
                        Button("管理") { state.page = .isolation }.buttonStyle(.link)
                    }
                }
                DisclosureGroup("网络详情") {
                    row("网络服务", [state.snapshot.service])
                    row("路由器下发的 DNS", state.snapshot.dhcpDNS)
                    row("本机 IP", [state.snapshot.ip])
                    row("网关", [state.snapshot.router])
                    row("网络接口", [state.snapshot.interface])
                }
            }

            if let last = state.logs.first {
                Section {
                    HStack(alignment: .top) {
                        StatusLabel(icon: last.level.icon, color: last.level.color, title: last.title, detail: last.detail)
                        Spacer()
                        Text(last.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                } header: {
                    HStack {
                        Text("最近操作")
                        Spacer()
                        Button("查看全部") { state.page = .logs }.buttonStyle(.link)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ title: String, _ values: [String]) -> some View {
        let text = values.filter { !$0.isEmpty }.joined(separator: ", ")
        return LabeledContent(title) { Text(text.isEmpty ? "—" : text).monospacedDigit().textSelection(.enabled) }
    }
}
