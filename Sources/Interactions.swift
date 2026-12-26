import AppKit
import Carbon

extension AppDelegate {
    func handle(_ event: NSEvent) -> Bool {
        let code = Int(event.keyCode)
        let flags = event.modifierFlags.intersection([.control, .option, .command, .shift])
        // Targeted events (including accessibility input) can bypass Carbon.
        if !model.recording, model.shortcutError.isEmpty,
            UInt32(event.keyCode) == model.shortcut.code,
            Shortcut.from(event)?.modifiers == model.shortcut.modifiers
        {
            if !event.isARepeat { toggle() }
            return true
        }
        if preferences?.isKeyWindow == true {
            if model.recording {
                if code == kVK_Escape {
                    model.recording = false
                } else if let shortcut = Shortcut.from(event) {
                    model.updateShortcut(shortcut)
                    updateStatus()
                } else {
                    model.shortcutError = "请配合 ⌘、⌥ 或 ⌃ 使用字母、数字或空格。"
                }
                return true
            }
            if code == kVK_Escape || (flags == .command && code == kVK_ANSI_W) {
                preferences?.close()
                return true
            }
            return false
        }
        guard model.visible, panel.isKeyWindow, model.confirmDelete == nil else { return false }
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        switch (code, flags) {
        case (kVK_Escape, []):
            if !model.query.term.isEmpty {
                model.query.term = ""
            } else if !model.queue.isEmpty {
                model.queue = []
            } else {
                hide()
            }
        case (kVK_UpArrow, []): model.move(-1)
        case (kVK_DownArrow, []): model.move(1)
        case (kVK_PageUp, []): model.move(-7)
        case (kVK_PageDown, []): model.move(7)
        case (kVK_Return, .command): model.toggleQueue()
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): model.deliver()
        case (kVK_Return, .shift): model.deliver(plain: true)
        case (kVK_ANSI_S, .command): model.change(.favorite)
        case (kVK_ANSI_P, .command): model.change(.pin)
        case (kVK_ANSI_F, .command): model.focus += 1
        case (kVK_ANSI_B, .command): model.query.favorites.toggle()
        case (kVK_ANSI_Comma, .command): showSettings()
        case (kVK_ANSI_W, .command): hide()
        case (kVK_ANSI_C, .command):
            if let editor = panel.firstResponder as? NSTextView, editor.selectedRange().length > 0 { return false }
            model.deliver(copy: true)
        case (kVK_Delete, .command): model.confirmDelete = model.current
        case (kVK_Tab, []), (kVK_Tab, .shift):
            let choices: [Kind?] = [nil] + Kind.allCases
            let index = choices.firstIndex(of: model.query.kind) ?? 0
            model.query.kind = choices[(index + (flags == .shift ? -1 : 1) + choices.count) % choices.count]
        default:
            guard flags == .command, let num = Int(event.charactersIgnoringModifiers ?? ""), num > 0,
                num <= min(9, model.rows.count)
            else { return false }
            model.selected = model.rows[num - 1].id
            model.deliver(single: true)
        }
        return true
    }
    func copy(_ text: String) {
        do {
            lastChange = try Clipboard.write(Payload(text: text), plain: true)
            model.showNotice("已复制")
        } catch { model.report(error) }
    }
    func paste(_ ids: [Int64], plain: Bool, copy: Bool) {
        model.refreshPermissions()
        // Check before closing the panel or touching the clipboard. Only an
        // explicit copy action is allowed to proceed without a paste target.
        guard model.canDeliver(copyOnly: copy, targetAvailable: target?.isTerminated == false) else { return }
        let direct = !copy
        generation += 1
        let ticket = generation
        let app = target
        model.busy = true
        let start = NSPasteboard.general.changeCount
        if direct {
            hide()
            if app?.isActive == false && front == nil { app?.activate() }
        }
        Task {
            defer { if generation == ticket { model.busy = false } }
            var expected = start
            do {
                if direct {
                    try await Task.sleep(for: .milliseconds(90))
                    for _ in 0..<16 where app?.isActive == false {
                        try await Task.sleep(for: .milliseconds(35))
                    }
                }
                for (i, id) in ids.enumerated() {
                    if i > 0 {
                        try await Task.sleep(for: .milliseconds(UserDefaults.standard.integer(forKey: "interval")))
                    }
                    guard generation == ticket else { return }
                    let body: Payload = try await withCheckedThrowingContinuation { continuation in
                        model.history.submit({ try $0.payload(id) }) { continuation.resume(with: $0) }
                    }
                    guard generation == ticket, direct || model.visible else { return }
                    guard expected == NSPasteboard.general.changeCount else { throw StoreFailure("剪贴板已变化，粘贴已停止") }
                    if direct, let app {
                        let gate = PasteGuard(pid: app.processIdentifier, change: expected)
                        guard gate.allows(front: front?.processIdentifier, current: NSPasteboard.general.changeCount),
                            !app.isTerminated, PasteEvent.allowed
                        else { throw StoreFailure("目标应用或权限已变化，粘贴已停止") }
                    }
                    lastChange = try Clipboard.write(body, plain: plain)
                    expected = lastChange
                    if direct, let app {
                        try PasteEvent.send(to: app.processIdentifier)
                    } else {
                        hide()
                    }
                }
            } catch {
                if generation == ticket {
                    if !model.visible { show() }
                    model.showNotice(error.localizedDescription)
                }
            }
        }
    }
}
