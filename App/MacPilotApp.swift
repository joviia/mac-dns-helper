import SwiftUI
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    static let repairCategory = "dns-problem"
    private static let repairAction = "repair"

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.repairCategory,
            actions: [UNNotificationAction(identifier: Self.repairAction, title: "立即修复")],
            intentIdentifiers: [])])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        Task { @MainActor in AppState.shared.start() }
        // 首次启动显示主窗口，之后（含开机启动）只驻留菜单栏
        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            Task { @MainActor in MainWindow.show() }
        }
    }

    /// 菜单栏图标可能被刘海遮住，再次打开应用时直接显示主窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Task { @MainActor in MainWindow.show() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if response.actionIdentifier == Self.repairAction {
            Task { @MainActor in AppState.shared.repair() }
        }
        done()
    }
}

@MainActor
enum MainWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(
                rootView: MainView().environmentObject(AppState.shared)))
            new.title = "MacPilot"
            new.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            new.isReleasedWhenClosed = false
            new.setContentSize(NSSize(width: 780, height: 620))
            new.center()
            window = new
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct MacPilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(state)
        } label: {
            Image(systemName: state.busy != nil ? "arrow.triangle.2.circlepath"
                  : state.health.needsRepair ? "bolt.trianglebadge.exclamationmark.fill" : "bolt.fill")
        }
    }
}

struct MenuContent: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        Text(state.busy.map { "正在执行：\($0)…" } ?? state.health.title)
        Text("DNS  \(state.snapshot.effectiveDNS.joined(separator: ", "))")
        Text("本机 IP  \(state.snapshot.ip)")
        Divider()
        Group {
            Button("一键修复 DNS") { state.repair() }
                .keyboardShortcut("d", modifiers: [.control, .option, .command])
            Button("清理 DNS 缓存") { state.flush() }
            Menu("切换 DNS") {
                ForEach(state.settings.profiles) { profile in
                    Button("\(profile.name)（\(profile.servers.joined(separator: ", "))）") { state.apply(profile) }
                }
            }
            Button("恢复自动 DNS") { state.resetToAuto() }
        }
        .disabled(state.busy != nil)
        Toggle("连接隔离（修复 GitHub 报错）", isOn: Binding(get: { state.settings.isolation },
                                                  set: { state.setIsolation($0) }))
            .disabled(state.busy != nil)
        Button("重新检测") { state.checkNow() }
        Divider()
        Button("打开主窗口") { MainWindow.show() }
        Button("退出 MacPilot") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
