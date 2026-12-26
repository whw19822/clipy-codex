import AppKit
import SwiftUI
import Testing

@testable import Clipy

@Test @MainActor func imageFileAndRTFRoundTrip() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let png = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 9, pixelsHigh: 6, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 32)?.representation(using: .png, properties: [:]))
    board.clearContents()
    board.setData(png, forType: .png)
    let picture = try #require(try Clipboard.read(board, front: editor, exclusions: [])?.0)
    #expect(picture.kind == .image)
    #expect(Clipboard.thumbnail(png)?.width == 9)
    try Clipboard.write(picture, plain: false, board: board)
    #expect(board.data(forType: .png) == png)
    #expect(throws: StoreFailure.self) { try Clipboard.write(picture, plain: true, board: board) }
    board.clearContents()
    let files = ["/tmp/hello world", "/tmp/文档"]
    board.writeObjects(files.map { NSURL(fileURLWithPath: $0) })
    let record = try #require(try Clipboard.read(board, front: editor, exclusions: [])?.0)
    #expect(record.kind == .file)
    #expect(record.text == files.joined(separator: "\n"))
    let value = NSAttributedString(string: "Clipy")
    let rich = try value.data(
        from: NSRange(location: 0, length: value.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    board.clearContents()
    board.setData(rich, forType: .rtf)
    let richItem = try #require(try Clipboard.read(board, front: editor, exclusions: [])?.0)
    #expect(richItem.text == "Clipy")
    #expect(richItem.rtf == rich)
}

@Test @MainActor func panelFlow() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let history = History(directory: directory)
    let model = Model(history: history)
    let samples = [
        "开始设计新的菜单栏图标", "https://developer.apple.com/design/", "let corners = RoundedRectangle(cornerRadius: 16)",
        "调研笔记 · 交互体验", "{\"name\":\"Clipy\",\"versions\":[1,2,3],\"offline\":true}", "#3979F8",
    ]
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        history.submit({ db in
            for (i, value) in samples.enumerated() {
                try db.insert(
                    Payload(text: value),
                    source: Source(id: "test", name: ["备忘录", "Safari", "Xcode", "文本编辑", "终端", "Sketch"][i]),
                    now: Date().addingTimeInterval(Double(i - 5) * 500))
            }
            try db.change(5, .favorite)
        }) { continuation.resume(with: $0) }
    }
    func settle() async throws {
        for _ in 0..<150 {
            if !model.loading && model.preview != nil { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw StoreFailure("等待预览超时 " + model.fault)
    }
    model.open()
    try await settle()
    #expect(model.rows.count == 6)
    #expect(model.current?.kind == .color)
    var delivered = [Int64]()
    model.perform = { ids, _, _ in delivered = ids }
    model.toggleQueue()
    model.toggleQueue()
    model.deliver()
    #expect(delivered == [6, 5])
    model.deliver(single: true)
    #expect(delivered == [4])
    model.deliver(copy: true)
    #expect(delivered == [4])
    #expect(model.queue == [6, 5])
    model.queue = []
    model.move(-1)
    try await settle()
    #expect(model.preview?.text.contains("\n") == true)
    if let folder = ProcessInfo.processInfo.environment["CLIPY_SNAPSHOTS"] {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 548), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: LauncherView(model: model))
        window.contentView = host
        window.setFrame(NSRect(x: -4096, y: -4096, width: 880, height: 548), display: true)
        window.orderFrontRegardless()
        defer { window.close() }
        for name in ["json", "color", "empty"] {
            if name == "color" {
                model.move(-1)
                try await settle()
            }
            if name == "empty" { model.close() }
            try await Task.sleep(for: .milliseconds(240))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        model.open()
        try await settle()
    }
    model.query = Query(term: "clpy", kind: .json, favorites: true)
    try await settle()
    #expect(model.rows.map(\.id) == [5])
    model.close()
    #expect(model.rows.isEmpty && model.selected == nil && model.preview == nil && model.query == Query())
}

@Test @MainActor func shortcutRecognition() throws {
    let event = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
            timestamp: 0, windowNumber: 0, context: nil, characters: "V",
            charactersIgnoringModifiers: "V", isARepeat: false, keyCode: 9))
    #expect(Shortcut.from(event) == Shortcut.standard)
    #expect(Shortcut.standard.label == "⇧⌘V")
}

@Test @MainActor func returnWithoutPastePermissionPreservesSelection() {
    let model = Model()
    model.visible = true
    model.query.term = "example"
    model.selected = 42
    model.queue = [3, 7]
    model.permission = false
    #expect(!model.canDeliver(copyOnly: false, targetAvailable: true))
    #expect(model.pasteIssue == .permission)
    #expect(model.visible && model.selected == 42 && model.queue == [3, 7])
    #expect(model.query.term == "example")
    #expect(model.canDeliver(copyOnly: true, targetAvailable: false))
    #expect(model.pasteIssue == nil)
    model.permission = true
    #expect(!model.canDeliver(copyOnly: false, targetAvailable: false))
    #expect(model.pasteIssue == .target)
    #expect(model.canDeliver(copyOnly: false, targetAvailable: true))
    #expect(model.pasteIssue == nil)
    model.close()
}
