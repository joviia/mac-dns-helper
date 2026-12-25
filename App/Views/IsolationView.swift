import SwiftUI

extension AppState {
    var isolationActive: Bool { settings.isolation && proxyRunning && snapshot.isolated }
    var isolationTitle: String { !settings.isolation ? "未开启" : isolationActive ? "运行中" : "未在当前网络生效" }
    var isolationColor: Color { !settings.isolation ? .secondary : isolationActive ? .green : .orange }
}

struct IsolationView: View {
    @EnvironmentObject private var state: AppState
    @State private var domains = ""

    private var parsed: [String] { Parsers.servers(domains.lowercased()) }
    private var invalid: String? { parsed.first { !Parsers.isValidDomain($0) } }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { state.settings.isolation }, set: { state.setIsolation($0) })) {
                    Text("连接隔离").font(.headline)
                    Text("解决打开 GitHub 时偶发的「Fastly error: unknown domain」")
                }
                .toggleStyle(.switch)
                .disabled(state.busy != nil)
                if state.settings.isolation {
                    LabeledContent("状态") {
                        HStack {
                            Text(state.isolationTitle).foregroundStyle(state.isolationColor)
                            if !state.isolationActive {
                                Button("重试") { state.setIsolation(true) }.disabled(state.busy != nil)
                            }
                        }
                    }
                    if state.isolationActive {
                        LabeledContent("当前连接") { Text("\(state.tunnelCount) 个").monospacedDigit() }
                    }
                }
            } footer: {
                note("开启或关闭后，请完全退出浏览器（⌘Q）再打开。")
            }
            Section {
                TextField("域名", text: $domains, axis: .vertical).lineLimit(2...5).labelsHidden()
                HStack {
                    Button("恢复默认") { domains = LocalProxy.defaultDomains.joined(separator: ", ") }
                        .disabled(parsed == LocalProxy.defaultDomains)
                    Spacer()
                    Button("保存") { state.settings.isolationDomains = parsed }
                        .disabled(parsed.isEmpty || invalid != nil || parsed == state.settings.isolationDomains)
                }
            } header: {
                Text("需要隔离的域名")
            } footer: {
                if let invalid {
                    note("「\(invalid)」不是有效的域名", color: .red)
                } else {
                    note("自动包含子域名，多个用逗号分隔。")
                }
            }
            Section("工作方式") {
                StatusLabel(icon: "arrow.triangle.branch", color: .accentColor, title: "每个域名使用独立连接",
                            detail: "避免浏览器把请求发到其他域名的连接上。")
                StatusLabel(icon: "lock.fill", color: .accentColor, title: "只在本机转发，不解密内容",
                            detail: "列表以外的网站不受影响，已配置其他代理的网络会被跳过。")
                StatusLabel(icon: "power", color: .accentColor, title: "需要 MacPilot 保持运行",
                            detail: "退出后浏览器会改为直连，建议在设置中打开「登录时自动启动」。")
            }
        }
        .formStyle(.grouped)
        .onAppear { domains = state.settings.isolationDomains.joined(separator: ", ") }
    }

    private func note(_ text: String, color: Color = .secondary) -> some View {
        Text(text).font(.callout).foregroundStyle(color).frame(maxWidth: .infinity, alignment: .leading)
    }
}
