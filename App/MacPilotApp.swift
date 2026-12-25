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

    static func show(_ page: Page? = nil) {
        if let page { AppState.shared.page = page }
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(
                rootView: MainView().environmentObject(AppState.shared)))
            new.title = "MacPilot"
            new.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            new.isReleasedWhenClosed = false
            new.setContentSize(NSSize(width: 820, height: 640))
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
        if !state.snapshot.effectiveDNS.isEmpty {
            Text("DNS：\(state.snapshot.effectiveDNS.joined(separator: ", "))")
        }
        Divider()
        Group {
            Button("一键修复 DNS") { state.repair() }
                .keyboardShortcut("d", modifiers: [.control, .option, .command])
            Button("清理 DNS 缓存") { state.flush() }
            Menu("切换 DNS") {
                Button("自动获取") { state.resetToAuto() }
                Divider()
                ForEach(state.settings.profiles) { profile in
                    Button("\(profile.name)（\(profile.servers.joined(separator: ", "))）") { state.apply(profile) }
                }
                Divider()
                Button("管理方案…") { MainWindow.show(.profiles) }
            }
        }
        .disabled(state.busy != nil)
        Toggle("连接隔离（修复 GitHub 报错）", isOn: Binding(get: { state.settings.isolation },
                                                  set: { state.setIsolation($0) }))
            .disabled(state.busy != nil)
        Button("重新检测") { state.checkNow() }
        Divider()
        Button("打开主窗口") { MainWindow.show() }
        Button("设置…") { MainWindow.show(.settings) }.keyboardShortcut(",")
        Divider()
        Text("版本 \(AppInfo.version)")
        Button("退出 MacPilot") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
