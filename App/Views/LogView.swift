import SwiftUI

struct LogView: View {
    @EnvironmentObject private var state: AppState
    @State private var confirming = false

    var body: some View {
        Group {
            if state.logs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 34)).foregroundStyle(.tertiary)
                    Text("还没有操作记录").font(.headline)
                    Text("修复、切换和异常检测的结果会显示在这里").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(state.logs) { entry in
                    HStack(alignment: .top) {
                        StatusLabel(icon: entry.level.icon, color: entry.level.color,
                                    title: entry.title, detail: entry.detail)
                        Spacer()
                        Text(entry.date.formatted(date: .abbreviated, time: .standard))
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .toolbar {
            Button { confirming = true } label: { Label("清空日志", systemImage: "trash") }
                .disabled(state.logs.isEmpty).help("清空日志")
        }
        .confirmationDialog("清空全部操作日志？", isPresented: $confirming) {
            Button("清空", role: .destructive) { state.clearLogs() }
            Button("取消", role: .cancel) {}
        } message: { Text("清空后无法恢复。") }
    }
}
