import SwiftUI

extension Swatch {
    var color: Color {
        Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }
}

struct EmptyHistory: View {
    @ObservedObject var model: Model
    func sheet(_ icon: String, _ colors: [Color], _ angle: Double, _ x: CGFloat, _ y: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 72, height: 85)
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.52), lineWidth: 1.4))
            .overlay(
                Image(systemName: icon).font(.system(size: 31, weight: .medium)).foregroundStyle(.white).shadow(
                    color: .black.opacity(0.08), radius: 2, y: 2)
            )
            .shadow(color: colors.last!.opacity(0.28), radius: 9, y: 7)
            .rotationEffect(.degrees(angle)).offset(x: x, y: y)
    }
    var body: some View {
        VStack(spacing: 12) {
            if model.query == Query() {
                ZStack {
                    sheet("link", [.mint, .teal], -19, -49, 6)
                    sheet("photo", [.pink.opacity(0.74), .purple], 18, 49, 6)
                    sheet("text.alignleft", [.cyan, .blue, .indigo], -4, 0, -5)
                }.padding(.bottom, 22).accessibilityHidden(true)
                Text(model.paused ? "已暂停记录" : model.blocked ? "允许 Clipy 读取剪贴板" : "复制的内容会出现在这里")
                    .font(.system(size: 21, weight: .semibold))
                if model.blocked {
                    Text("在系统设置中将 Clipy 的剪贴板访问设为“始终允许”。").foregroundStyle(.secondary)
                    Button("打开 Clipy 设置") { model.presentSettings() }.buttonStyle(.glass)
                } else if model.paused {
                    Button("继续记录") { model.paused = false }.buttonStyle(.glass)
                } else {
                    Text("试着复制一段文字、一张图片或一个文件。历史记录仅保存在这台 Mac 上。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                    HStack(spacing: 15) {
                        hint("↑ ↓", "选择")
                        hint("↩", "粘贴")
                        hint("⇧↩", "纯文本")
                        hint("⌘↩", "加入队列")
                    }.padding(.top, 16)
                }
            } else {
                Image(systemName: model.query.favorites ? "star" : "magnifyingglass").font(
                    .system(size: 38, weight: .light)
                ).foregroundStyle(.secondary)
                Text(model.query.favorites ? "没有符合条件的收藏" : "没有匹配的记录").font(.title3.weight(.medium))
                Button("清除筛选和搜索") { model.query = Query() }.buttonStyle(.glass)
            }
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            Keycap(key)
            Text(label)
        }.font(.system(size: 12)).foregroundStyle(.secondary)
    }
}

struct DetailView: View {
    @ObservedObject var model: Model
    var body: some View {
        if let row = model.current {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: row.kind.symbol).foregroundStyle(row.kind.tint)
                    Text(row.kind.title).font(.system(size: 13, weight: .semibold))
                    if row.rich && row.kind != .rich { Text("·  富文本").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    ToolIcon(
                        symbol: row.pinned ? "pin.fill" : "pin", hint: "置顶  ⌘P", tint: row.pinned ? .blue : .secondary
                    ) { model.change(.pin) }
                    ToolIcon(
                        symbol: row.favorite ? "star.fill" : "star", hint: "收藏  ⌘S",
                        tint: row.favorite ? .orange : .secondary
                    ) { model.change(.favorite) }
                    ToolIcon(symbol: "trash", hint: "删除  ⌘⌫") { model.confirmDelete = row }
                }.padding(.leading, 20).padding(.trailing, 13).frame(height: 52)
                if let preview = model.preview, preview.id == row.id {
                    content(row, preview).id(row.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.horizontal, 20).padding(.vertical, 6)
                    actions(row, preview).controlSize(.small).padding(.horizontal, 18).padding(.vertical, 12)
                    Divider().padding(.horizontal, 18)
                    HStack(spacing: 5) {
                        Text(row.source.name).truncationMode(.tail)
                        Text("·")
                        Text(
                            row.time.formatted(
                                .dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute()))
                        Spacer()
                        if row.kind != .file && row.kind != .image { Text("\(preview.length) 字符  ·") }
                        Text(Usage.format(row.size))
                    }.font(.system(size: 11)).lineLimit(1).foregroundStyle(.secondary)
                        .frame(height: 41).padding(.horizontal, 19)
                } else {
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder func content(_ row: Record, _ p: Preview) -> some View {
        if let image = p.image {
            Image(decorative: image, scale: 1).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 9))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if row.kind == .color, let value = Swatch(p.text) {
            VStack(alignment: .leading, spacing: 10) {
                RoundedRectangle(cornerRadius: 13).fill(value.color)
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(.primary.opacity(0.08)))
                Text(value.hex).font(.system(size: 23, weight: .semibold, design: .monospaced))
                Text(value.rgb).font(.system(size: 13, design: .monospaced)).foregroundStyle(.secondary)
            }.textSelection(.enabled)
        } else if row.kind == .file {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 15) {
                    ForEach(Array(p.files.enumerated()), id: \.offset) { _, file in
                        if let u = URL(string: file) {
                            HStack {
                                Image(systemName: "doc.fill").foregroundStyle(.cyan).font(.title)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(u.lastPathComponent).font(.headline)
                                    Text(u.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
                                }
                            }.textSelection(.enabled)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if row.kind == .link, let host = Detect.webURL(p.text)?.host {
                        Label(host, systemImage: "globe").font(.system(size: 19, weight: .semibold))
                    }
                    if row.kind == .rich, let rtf = p.rtf,
                        let value = NSAttributedString(rtf: rtf, documentAttributes: nil)
                    {
                        Text(
                            AttributedString(
                                value.attributedSubstring(from: NSRange(location: 0, length: min(value.length, 16000))))
                        )
                    } else if row.kind == .json || row.kind == .code {
                        Text(highlight(p.text)).font(.system(size: 13, design: .monospaced)).lineSpacing(5)
                    } else {
                        Text(verbatim: p.text).font(.system(size: 15)).lineSpacing(6)
                            .foregroundStyle(row.kind == .link ? Color.teal : Color.primary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
        }
    }
    func highlight(_ text: String) -> AttributedString {
        var output = AttributedString()
        guard text.utf8.count < 12000,
            let regex = try? NSRegularExpression(
                pattern:
                    #""(?:\\.|[^"\\])*"|//[^\n]*|\b(?:true|false|null|let|var|func|if|else|class|return|struct|import|def|const|function|async|await|\d+)\b"#
            )
        else { return AttributedString(text) }
        let ns = text as NSString
        var end = 0
        for hit in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            output += AttributedString(ns.substring(with: NSRange(location: end, length: hit.range.location - end)))
            let token = ns.substring(with: hit.range)
            var part = AttributedString(token)
            part.foregroundColor = token.hasPrefix("\"") ? .teal : token.hasPrefix("//") ? .secondary : .purple
            output += part
            end = NSMaxRange(hit.range)
        }
        output += AttributedString(ns.substring(from: end))
        return output
    }
    @ViewBuilder func actions(_ row: Record, _ p: Preview) -> some View {
        HStack(spacing: 8) {
            switch row.kind {
            case .color:
                if let value = Swatch(p.text) {
                    Button("复制 HEX") { model.copyString(value.hex) }
                    Button("复制 RGB") { model.copyString(value.rgb) }
                }
            case .json:
                Button("复制格式化 JSON") { model.transform { Detect.json($0.text, pretty: true) } }
                Button("复制紧凑 JSON") { model.transform { Detect.json($0.text, pretty: false) } }
            case .link:
                Button("打开链接") {
                    model.dismiss()
                    if let u = Detect.webURL(p.text) { NSWorkspace.shared.open(u) }
                }
                Button("复制域名") { model.transform { Detect.webURL($0.text)?.host } }
            case .file:
                Button("在 Finder 中显示") {
                    model.dismiss()
                    NSWorkspace.shared.activateFileViewerSelecting(p.files.compactMap(URL.init(string:)))
                }
                Button("复制路径") { model.transform { $0.text } }
            case .code:
                Button("复制代码") { model.transform { $0.text } }
                Button("复制 Markdown") { model.transform { "\u{60}\u{60}\u{60}\n" + $0.text + "\n\u{60}\u{60}\u{60}" } }
            case .rich, .text:
                Button("复制纯文本") { model.transform { $0.text } }
                Button("合并为一行") {
                    model.transform { $0.text.split(whereSeparator: \.isNewline).joined(separator: " ") }
                }
            case .image:
                Text(p.text).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}
