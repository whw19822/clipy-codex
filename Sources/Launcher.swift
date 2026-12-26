import SwiftUI

extension Kind {
    var tint: Color {
        switch self {
        case .text: return .blue
        case .link: return .teal
        case .color: return .pink
        case .code: return .indigo
        case .json: return .orange
        case .file: return .cyan
        case .image: return .purple
        case .rich: return .mint
        }
    }
}

struct Keycap: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(value).font(.system(size: 11, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 18)
            .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.07), lineWidth: 0.6))
    }
}

struct ToolIcon: View {
    let symbol: String
    let hint: String
    var tint = Color.secondary
    let action: () -> Void
    @ViewState private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(tint)
                .frame(width: 29, height: 29)
                .background(.primary.opacity(hovered ? 0.08 : 0), in: Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain).onHover { hovered = $0 }.help(hint).accessibilityLabel(hint)
    }
}

struct LauncherView: View {
    @ObservedObject var model: Model
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) var scheme
    var body: some View {
        VStack(spacing: 0) {
            header
            if let issue = model.pasteIssue {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    if issue == .permission {
                        Text("无法直接粘贴，请为当前 Clipy 开启辅助功能权限。")
                            .help(Bundle.main.bundlePath)
                        Button("前往授权…") { model.requestPasteAccess() }
                    } else {
                        Text("未找到粘贴目标。请在目标应用中点好插入位置，再呼出 Clipy。")
                    }
                    Spacer()
                    Button("仅复制所选记录  ⌘C") { model.deliver(copy: true) }.disabled(model.current == nil)
                    ToolIcon(symbol: "xmark", hint: "关闭提示") { model.pasteIssue = nil }
                }
                .font(.callout).controlSize(.small).padding(.horizontal, 18).padding(.bottom, 8)
            }
            Divider().padding(.horizontal, 16)
            if model.rows.isEmpty {
                if model.loading {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyHistory(model: model)
                }
            } else {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        Results(model: model).frame(width: geo.size.width * 0.418)
                        DetailView(model: model)
                            .background(
                                Color(nsColor: .textBackgroundColor).opacity(scheme == .dark ? 0.62 : 0.83),
                                in: RoundedRectangle(cornerRadius: 18)
                            )
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.06)))
                            .padding(.trailing, 12).padding(.vertical, 10)
                    }
                }
            }
            Divider().padding(.horizontal, 16)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.54))
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(
                .white.opacity(scheme == .dark ? 0.20 : 0.63), lineWidth: 1)
        )
        .onChange(of: model.focus) { focused = true }
        .onChange(of: model.visible) { focused = model.visible }
        .alert(
            "删除这条记录？",
            isPresented: Binding(get: { model.confirmDelete != nil }, set: { if !$0 { model.confirmDelete = nil } }),
            presenting: model.confirmDelete
        ) { row in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { model.change(.delete, id: row.id) }
        } message: { _ in
            Text("删除后无法恢复。原文件不会受到影响。")
        }
    }

    private var header: some View {
        HStack(spacing: 13) {
            Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium)).foregroundStyle(.secondary)
            TextField("搜索剪贴板历史", text: $model.query.term)
                .textFieldStyle(.plain).font(.system(size: 19)).focused($focused)
                .disableAutocorrection(true).accessibilityLabel("搜索剪贴板历史")
            if !model.query.term.isEmpty {
                ToolIcon(symbol: "xmark.circle.fill", hint: "清除搜索  Esc") {
                    model.query.term = ""
                    focused = true
                }
            }
            HStack(spacing: 8) {
                Button {
                    model.query.favorites.toggle()
                } label: {
                    Image(systemName: model.query.favorites ? "star.fill" : "star")
                        .foregroundStyle(model.query.favorites ? Color.orange : .primary)
                        .frame(width: 20, height: 22)
                }.buttonStyle(.glass).buttonBorderShape(.circle).help("仅看收藏  ⌘B").accessibilityLabel("仅看收藏")
                Menu {
                    Button {
                        model.query.kind = nil
                    } label: {
                        Label("全部类型", systemImage: "square.grid.2x2")
                    }
                    Divider()
                    ForEach(Kind.allCases, id: \.self) { k in
                        Button {
                            model.query.kind = k
                        } label: {
                            Label(k.title, systemImage: k.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: model.query.kind?.symbol ?? "line.3.horizontal.decrease")
                        Text(model.query.kind?.title ?? "全部类型")
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 30)
                        .contentShape(Capsule())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .padding(.horizontal, 10).frame(height: 30).contentShape(Capsule())
                    .glassEffect(.regular.interactive()).help("切换类型  Tab / ⇧Tab")
                ToolIcon(symbol: "gearshape", hint: "设置  ⌘,") { model.presentSettings() }
            }
        }.padding(.leading, 24).padding(.trailing, 17).frame(height: 65)
    }

    @ViewBuilder private var status: some View {
        if !model.notice.isEmpty {
            Text(model.notice).foregroundStyle(.primary)
        } else if !model.fault.isEmpty {
            Text(model.fault).foregroundStyle(.orange).help(model.fault)
        } else if !model.shortcutError.isEmpty || model.blocked {
            Button(model.blocked ? "请允许读取剪贴板 ›" : "请重新设置快捷键 ›") { model.presentSettings() }.foregroundStyle(.orange)
        } else if model.paused {
            Button("已暂停 · 继续记录") { model.paused = false }.foregroundStyle(.orange)
        } else {
            Circle().fill(.green).frame(width: 7, height: 7)
            Text("Clipy").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.primary)
            Text("·  \(model.rows.count) 条").monospacedDigit()
            if !model.permission {
                Divider().frame(height: 12).padding(.horizontal, 3)
                Button("启用直接粘贴") { model.requestPasteAccess() }.foregroundStyle(.blue)
            }
        }
    }
    private var footer: some View {
        HStack(spacing: 8) {
            status
            Spacer(minLength: 4)
            if !model.queue.isEmpty {
                Button {
                    model.queue.removeAll()
                } label: {
                    Label("清空队列 \(model.queue.count)", systemImage: "xmark.circle")
                }.foregroundStyle(.blue)
            }
            if let row = model.current {
                Button {
                    model.toggleQueue()
                } label: {
                    HStack(spacing: 5) {
                        Text(model.queue.contains(row.id) ? "移出队列" : "加入队列")
                        Keycap("⌘↩")
                    }
                }.help("按加入顺序连续粘贴")
                Divider().frame(height: 13).padding(.horizontal, 4)
                Menu {
                    Button("复制所选记录      ⌘C") { model.deliver(copy: true) }
                    Button("纯文本粘贴      ⇧↩") { model.deliver(plain: true) }.disabled(
                        row.kind == .image && model.queue.isEmpty)
                    Divider()
                    Button(row.favorite ? "取消收藏      ⌘S" : "收藏      ⌘S") { model.change(.favorite) }
                    Button(row.pinned ? "取消置顶      ⌘P" : "置顶      ⌘P") { model.change(.pin) }
                    Divider()
                    Button("删除记录…      ⌘⌫", role: .destructive) { model.confirmDelete = row }
                } label: {
                    Label("更多操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly).font(.system(size: 17))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing, 5)
                Button {
                    model.deliver()
                } label: {
                    HStack(spacing: 9) {
                        Text(model.queue.count > 1 ? "粘贴 \(model.queue.count) 条" : "粘贴")
                        Image(systemName: "return").font(.caption.bold())
                    }.font(.system(size: 13, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 8).frame(
                        height: 22)
                }.buttonStyle(.glassProminent).tint(.blue).disabled(model.busy || model.loading)
                    .help(
                        !model.permission
                            ? "直接粘贴需要辅助功能权限，按 ⌘C 可仅复制"
                            : model.target.isEmpty ? "请从目标应用呼出 Clipy" : "粘贴到 \(model.target)  ↩")
            } else {
                Text("呼出面板")
                Keycap(model.shortcut.label)
            }
        }
        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
        .lineLimit(1).padding(.leading, 23).padding(.trailing, 16).frame(height: 54)
    }
}

struct Results: View {
    @ObservedObject var model: Model
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(model.rows) { item in
                        ResultRow(
                            history: model.history, row: item, selected: model.selected == item.id,
                            rank: model.queue.firstIndex(of: item.id).map { $0 + 1 },
                            shortcut: model.rows.prefix(9).firstIndex(where: { $0.id == item.id }).map { $0 + 1 }
                        )
                        .onTapGesture(count: 2) {
                            model.selected = item.id
                            model.deliver(single: true)
                        }
                        .onTapGesture { model.selected = item.id }
                        .contextMenu {
                            Button("加入或移出队列") {
                                model.selected = item.id
                                model.toggleQueue()
                            }
                            Button(item.favorite ? "取消收藏" : "收藏") { model.change(.favorite, id: item.id) }
                            Button(item.pinned ? "取消置顶" : "置顶") { model.change(.pin, id: item.id) }
                            Divider()
                            Button("删除…", role: .destructive) { model.confirmDelete = item }
                        }
                        .id(item.id)
                    }
                }.padding(10)
            }
            .onChange(of: model.selected) { _, id in if let id { reader.scrollTo(id) } }
            .onChange(of: model.rows.first?.id) { if let id = model.selected { reader.scrollTo(id) } }
        }
    }
}

struct ResultRow: View {
    let history: History
    let row: Record
    let selected: Bool
    let rank: Int?
    let shortcut: Int?
    @ViewState private var hovering = false
    var relative: String {
        let seconds = max(0, Int(-row.time.timeIntervalSinceNow))
        switch seconds {
        case 0..<60: return "刚刚"
        case 60..<3600: return "\(seconds/60) 分钟前"
        case 3600..<86400: return "\(seconds/3600) 小时前"
        default: return row.time.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day())
        }
    }
    var body: some View {
        HStack(spacing: 11) {
            if let rank {
                Text("\(rank)").font(.headline).foregroundStyle(.white).frame(width: 34, height: 34)
                    .background(.blue, in: Circle())
            } else if row.kind == .image {
                ImageTile(history: history, id: row.id)
            } else if row.kind == .color, let color = Swatch(row.title) {
                RoundedRectangle(cornerRadius: 10).fill(color.color).frame(width: 34, height: 34)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.1)))
            } else {
                Image(systemName: row.kind.symbol).foregroundStyle(row.kind.tint).font(
                    .system(size: 16, weight: .medium)
                )
                .frame(width: 34, height: 34).background(
                    row.kind.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).font(.system(size: 14, weight: .medium))
                HStack(spacing: 5) {
                    Text(row.source.name).truncationMode(.tail)
                    Text("·")
                    Text(relative).fixedSize()
                }.foregroundStyle(.secondary).font(.system(size: 11))
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 5) {
                if row.pinned { Image(systemName: "pin.fill").foregroundStyle(.blue) }
                if row.favorite { Image(systemName: "star.fill").foregroundStyle(.orange) }
                if let shortcut { Text("⌘\(shortcut)").monospacedDigit().foregroundStyle(.tertiary) }
            }.font(.system(size: 11))
        }
        .lineLimit(1).padding(.horizontal, 11).frame(height: 56)
        .background(
            selected ? Color.blue.opacity(0.16) : Color.primary.opacity(hovering ? 0.055 : 0),
            in: RoundedRectangle(cornerRadius: 13)
        )
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Select the property wrapper explicitly on SDKs that also expose a State macro.
typealias ViewState<Value> = SwiftUI.State<Value>

private struct ImageTile: View {
    let history: History
    let id: Int64
    @ViewState private var thumbnail: CGImage?
    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 2).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.purple)
            }
        }
        .frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 9))
        .task(id: id) {
            // Ignore fast scrolls. Never retain full-sized image data in a row.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, thumbnail == nil else { return }
            let result: CGImage? = await withCheckedContinuation { continuation in
                history.submit({ db in
                    try db.payload(id).image.flatMap { Clipboard.thumbnail($0, size: 80) }
                }) { continuation.resume(returning: try? $0.get()) }
            }
            if !Task.isCancelled { thumbnail = result }
        }
        .onDisappear { thumbnail = nil }
    }
}
