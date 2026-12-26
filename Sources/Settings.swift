import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: Model
    @AppStorage("days") private var days = 90
    @AppStorage("mb") private var mb = 512
    @AppStorage("count") private var count = 20000
    @AppStorage("interval") private var interval = 350
    @ViewState private var section = 0
    @ViewState private var confirm = false
    @ViewState private var eraseAll = false
    private let sections = ["通用", "隐私", "存储", "快捷键"]
    var body: some View {
        VStack(spacing: 0) {
            Picker("设置", selection: $section) {
                ForEach(sections.indices, id: \.self) { i in Text(sections[i]).tag(i) }
            }.labelsHidden().pickerStyle(.segmented).fixedSize().padding(.vertical, 12)
                .onChange(of: section) { model.recording = false }
            Form {
                switch section {
                case 0: general
                case 1: privacy
                case 2: storage
                default: shortcuts
                }
            }.formStyle(.grouped)
            if !model.fault.isEmpty { Text(model.fault).font(.caption).foregroundStyle(.orange).padding(.bottom, 8) }
            Divider()
            HStack {
                Text("Clipy  1.0.1").font(.system(size: 12, weight: .semibold, design: .rounded))
                Spacer()
                Button("退出 Clipy") { NSApp.terminate(nil) }
            }.font(.caption).foregroundStyle(.secondary).buttonStyle(.plain).padding(.horizontal, 20).frame(height: 37)
        }
        .frame(width: 546, height: 495)
        .alert(eraseAll ? "清空全部历史记录？" : "清除普通记录？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                let all = eraseAll
                model.mutate { try $0.clear(all: all) }
            }
        } message: {
            Text(eraseAll ? "包括收藏和置顶。此操作无法撤销。" : "将保留收藏和置顶。此操作无法撤销。")
        }
    }
    @ViewBuilder private var general: some View {
        Section {
            Toggle("登录时启动 Clipy", isOn: Binding(get: { model.login }, set: model.loginToggle))
            if !model.loginMessage.isEmpty { Text(model.loginMessage).foregroundStyle(.orange).font(.caption) }
            Toggle("自动记录剪贴板", isOn: Binding(get: { !model.paused }, set: { model.paused = !$0 }))
            LabeledContent("全局快捷键") {
                Button(model.recording ? "按下组合键…  Esc 取消" : model.shortcut.label) {
                    model.recording.toggle()
                }.frame(minWidth: 70)
                Button("恢复默认") { model.updateShortcut(.standard) }
            }
            if !model.shortcutError.isEmpty { Text(model.shortcutError).font(.caption).foregroundStyle(.orange) }
            Picker("连续粘贴间隔", selection: $interval) {
                ForEach([200, 350, 500, 750, 1000, 1500], id: \.self) { Text("\($0) 毫秒").tag($0) }
            }
        }
        Section("系统权限") {
            LabeledContent {
                if model.permission {
                    Label("已启用", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("启用直接粘贴…") { model.requestPasteAccess() }
                }
            } label: {
                Text("辅助功能")
                Text("允许将所选记录粘贴到上一个应用。")
            }
            LabeledContent("运行位置") {
                Text(Bundle.main.bundlePath).font(.caption).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(Bundle.main.bundlePath)
            }
            LabeledContent {
                if model.boardAccess == .alwaysAllow {
                    Label("始终允许", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if model.blocked {
                    Button("系统设置…") { openSettings("Privacy_Pasteboard") }
                } else {
                    Text("首次复制时请求").foregroundStyle(.secondary)
                }
            } label: {
                Text("剪贴板访问")
                Text("在系统设置中选择“始终允许”以持续记录。")
            }
        }
    }
    private func openSettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
    @ViewBuilder private var privacy: some View {
        Section("排除的应用") {
            if model.excluded.isEmpty {
                Text("添加应用后，从中复制的内容将不再记录。").foregroundStyle(.secondary)
            }
            ForEach(model.excluded, id: \.self) { id in
                HStack {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(
                            width: 24, height: 24)
                        Text(url.deletingPathExtension().lastPathComponent)
                    } else {
                        Text(id)
                    }
                    Spacer()
                    Button {
                        model.excluded.removeAll { $0 == id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }.buttonStyle(.plain).help("取消排除")
                }
            }
            Button("添加应用…", systemImage: "plus") {
                let dialog = NSOpenPanel()
                dialog.allowedContentTypes = [.application]
                dialog.directoryURL = URL(fileURLWithPath: "/Applications")
                dialog.allowsMultipleSelection = true
                dialog.prompt = "排除"
                if dialog.runModal() == .OK {
                    for url in dialog.urls {
                        if let id = Bundle(url: url)?.bundleIdentifier, !model.excluded.contains(id) {
                            model.excluded.append(id)
                        }
                    }
                }
            }
        }
        Section("本机隐私") {
            Label("自动跳过带有保密、临时或自动生成标记的内容，以及常见密码管理器。", systemImage: "lock.shield")
            Text("来源由前台应用和剪贴板来源标记判断。未标记的密码或验证码仍可能被记录，复制敏感信息前可暂停记录。")
            Text("历史仅存放在当前用户的本地数据库中，未单独加密。文件只保存路径。")
        }.font(.callout).foregroundStyle(.secondary)
    }
    @ViewBuilder private var storage: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(model.usage.count) 条记录").font(.headline)
                    Spacer()
                    Text("\(Usage.format(model.usage.bytes)) / \(mb) MiB").foregroundStyle(.secondary)
                }
                ProgressView(value: min(1, Double(model.usage.bytes) / Double(mb * 1_048_576)))
                Text("数据库占用 \(Usage.format(model.usage.disk))，收藏和置顶内容占 \(Usage.format(model.usage.protected))。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("保留时间", selection: $days) {
                ForEach([1, 7, 30, 90, 180, 365, 0], id: \.self) { Text($0 == 0 ? "不限" : "\($0) 天").tag($0) }
            }
            Picker("记录上限", selection: $count) {
                ForEach([100, 500, 1000, 5000, 10000, 20000, 50000], id: \.self) { Text("\($0) 条").tag($0) }
            }
            Picker("内容容量", selection: $mb) {
                ForEach([64, 128, 256, 512, 1024, 2048, 4096], id: \.self) { Text("\($0) MiB").tag($0) }
            }
        } footer: {
            Text("写入时和每小时清理最早的记录。收藏和置顶受保护，可超出上限。单条记录最大 48 MiB。")
        }
        Section {
            HStack {
                Button("按规则清理") { model.clean() }
                Spacer()
                Button("清除普通记录…") {
                    eraseAll = false
                    confirm = true
                }
                Button("清空全部…", role: .destructive) {
                    eraseAll = true
                    confirm = true
                }
            }.disabled(model.usage.count == 0)
        }
    }
    private var shortcuts: some View {
        let items = [
            ("呼出或收起面板", model.shortcut.label), ("选择记录", "↑   ↓"), ("切换类型", "Tab   ⇧Tab"), ("仅看收藏", "⌘B"),
            ("粘贴所选记录或队列", "↩"), ("纯文本粘贴", "⇧↩"), ("加入或移出粘贴队列", "⌘↩"), ("快速选择并粘贴", "⌘1 – ⌘9"),
            ("仅复制", "⌘C"), ("收藏或取消收藏", "⌘S"), ("置顶或取消置顶", "⌘P"), ("删除所选记录", "⌘⌫"),
            ("聚焦搜索", "⌘F"), ("打开设置", "⌘,"), ("清空搜索、清空队列或收起面板", "Esc"),
        ]
        return Section {
            ForEach(items.indices, id: \.self) { i in
                LabeledContent(items[i].0) { Keycap(items[i].1) }
            }
        }
    }
}
