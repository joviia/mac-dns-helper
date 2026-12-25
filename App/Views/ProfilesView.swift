import SwiftUI

struct ProfilesView: View {
    @EnvironmentObject private var state: AppState
    @State private var editing: DNSProfile?
    @State private var deleting: DNSProfile?

    var body: some View {
        Form {
            Section {
                HStack {
                    description("自动获取", "使用路由器下发的 DNS，适合大多数情况")
                    Spacer()
                    if !state.snapshot.service.isEmpty, state.snapshot.manualDNS.isEmpty {
                        inUse
                    } else {
                        Button("使用") { state.resetToAuto() }.disabled(state.busy != nil)
                    }
                }
            }
            Section {
                if state.settings.profiles.isEmpty {
                    Text("还没有方案，点击右上角的「新增方案」添加").foregroundStyle(.secondary)
                }
                ForEach(state.settings.profiles) { profile in
                    HStack {
                        description(profile.name, profile.servers.joined(separator: ", "))
                        Spacer()
                        if state.snapshot.manualDNS == profile.servers {
                            inUse
                        } else {
                            Button("使用") { state.apply(profile) }.disabled(state.busy != nil)
                        }
                        Menu {
                            Button("编辑…") { editing = profile }
                            Button("删除…", role: .destructive) { deleting = profile }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help("更多操作").accessibilityLabel("\(profile.name)的更多操作")
                    }
                }
            } header: {
                Text("自定义方案")
            } footer: {
                Text("切换前会先确认 DNS 服务器能响应，没有响应时不做修改。")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .toolbar {
            Button { editing = DNSProfile(name: "", servers: []) } label: { Label("新增方案", systemImage: "plus") }
                .help("新增方案")
        }
        .sheet(item: $editing) { ProfileEditor(profile: $0) }
        .confirmationDialog("删除「\(deleting?.name ?? "")」？",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { profile in
            Button("删除", role: .destructive) { state.settings.profiles.removeAll { $0.id == profile.id } }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("只删除这个方案，不会改变当前的 DNS。") }
    }

    private var inUse: some View {
        Label("使用中", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
    }

    private func description(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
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
    private var problem: String? {
        if let bad = parsed.first(where: { !DNSCommands.isValidIP($0) }) { return "「\(bad)」不是有效的 IP 地址" }
        return parsed.count > 8 ? "最多填写 8 个地址" : nil
    }
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !parsed.isEmpty && problem == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(profile.servers.isEmpty ? "新增 DNS 方案" : "编辑 DNS 方案").font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top], 20)
            Form {
                Section {
                    TextField("名称", text: $name, prompt: Text("例如：公司网络"))
                    TextField("DNS 地址", text: $servers, prompt: Text("例如：223.5.5.5"))
                } footer: {
                    Text(problem ?? "多个地址用逗号分隔").font(.callout)
                        .foregroundStyle(problem == nil ? Color.secondary : Color.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.keyboardShortcut(.defaultAction).disabled(!valid)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 420, height: 250)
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
