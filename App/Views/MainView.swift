import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case overview = "概览", profiles = "DNS 方案", isolation = "连接隔离", logs = "操作日志", settings = "设置"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: return "speedometer"
        case .profiles: return "network"
        case .isolation: return "arrow.triangle.branch"
        case .logs: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
}

enum AppInfo {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
    static let repository = URL(string: "https://github.com/joviia/mac-dns-helper")!
    static let releases = repository.appendingPathComponent("releases")
    static let issues = repository.appendingPathComponent("issues")
}

struct MainView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Page?>(get: { state.page }, set: { if let page = $0 { state.page = page } })) {
                Section("DNS") { item(.overview); item(.profiles) }
                Section("网络") { item(.isolation) }
                Section("应用") { item(.logs); item(.settings) }
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
            .safeAreaInset(edge: .bottom) {
                Text("MacPilot \(AppInfo.version)")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 12)
            }
        } detail: {
            Group {
                switch state.page {
                case .overview: OverviewView()
                case .profiles: ProfilesView()
                case .isolation: IsolationView()
                case .logs: LogView()
                case .settings: SettingsView()
                }
            }
            .navigationTitle(state.page.rawValue)
            // 每页都有工具栏，切换页面时标题栏高度才不会跳动
            .toolbar {
                Button { state.checkNow() } label: { Label("重新检测", systemImage: "arrow.clockwise") }
                    .disabled(state.checking || state.busy != nil).help("重新检测 DNS 和网络状态")
            }
        }
        .frame(minWidth: 720, minHeight: 500)
        .alert("MacPilot", isPresented: Binding(get: { state.message != nil },
                                                set: { if !$0 { state.message = nil } })) {
            Button("好") {}
        } message: { Text(state.message ?? "") }
    }

    private func item(_ page: Page) -> some View {
        Label(page.rawValue, systemImage: page.icon).tag(page)
    }
}

/// 图标 + 标题 + 说明，各页面共用。
struct StatusLabel: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension LogEntry.Level {
    var icon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .success: return .green
        case .warning: return .orange
        case .failure: return .red
        }
    }
}
