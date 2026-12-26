import Carbon
import SwiftUI

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Model()
    var status: NSStatusItem!
    var hotKey: HotKey!
    var panel: LauncherPanel!
    var preferences: NSWindow?
    var keyboard: Any?
    var lastChange = 0
    var target: NSRunningApplication?
    var previous: NSRunningApplication?
    var sessionActive = true
    var generation = 0
    var front: NSRunningApplication? {
        let app = NSWorkspace.shared.frontmostApplication
        return app?.processIdentifier == getpid() ? nil : app
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMenu()
        model.presentSettings = { [weak self] in self?.showSettings() }
        model.dismiss = { [weak self] in self?.hide() }
        model.perform = { [weak self] in self?.paste($0, plain: $1, copy: $2) }
        model.copyString = { [weak self] in self?.copy($0) }
        model.pauseChanged = { [weak self] in self?.updateStatus() }
        hotKey = HotKey { [weak self] in self?.toggle() }
        model.register = { [weak self] in self?.hotKey.register($0) ?? false }
        model.updateShortcut(model.shortcut)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.target = self
        status.button?.action = #selector(clicked)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatus()
        panel = LauncherPanel(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 548),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.title = "Clipy"
        panel.animationBehavior = .utilityWindow
        panel.contentView = NSHostingView(rootView: LauncherView(model: model))
        panel.delegate = self
        keyboard = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event) == true ? nil : event
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for event in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            center.addObserver(self, selector: #selector(sleepSession), name: event, object: nil)
        }
        for event in [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self, selector: #selector(wakeSession), name: event, object: nil)
        }
        previous = front
        model.clean()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.32, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkBoard() }
        }
        timer.tolerance = 0.06
        _ = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.clean() }
        }
        if !UserDefaults.standard.bool(forKey: "hasLaunched") || !model.shortcutError.isEmpty {
            UserDefaults.standard.set(true, forKey: "hasLaunched")
            DispatchQueue.main.async { self.show() }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !model.visible { show() }
        return true
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if model.visible { position() }
    }
    func applicationWillTerminate(_ notification: Notification) {
        model.history.queue.sync {}
    }
    private func configureMenu() {
        let main = NSMenu()
        let appMenu = NSMenu(title: "Clipy")
        appMenu.addItem(withTitle: "退出 Clipy", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        main.addItem(appItem)
        appItem.submenu = appMenu
        let edit = NSMenu(title: "编辑")
        for (name, action, key) in [
            ("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"),
            ("全选", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        main.addItem(editItem)
        editItem.submenu = edit
        NSApp.mainMenu = main
    }
    @objc private func activated(_ note: Notification) {
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            app.processIdentifier != getpid()
        {
            checkBoard()
            previous = app
        }
    }
    @objc private func sleepSession() {
        sessionActive = false
        generation += 1
        model.busy = false
        hide()
    }
    @objc private func wakeSession() {
        lastChange = NSPasteboard.general.changeCount
        sessionActive = true
    }
    func updateStatus() {
        status?.button?.image = NSImage(
            systemSymbolName: model.paused ? "pause.circle" : "clipboard", accessibilityDescription: "Clipy")
        status?.button?.toolTip = "Clipy  " + model.shortcut.label
        lastChange = NSPasteboard.general.changeCount
    }
    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            for (title, action) in [
                ("打开 Clipy    " + model.shortcut.label, #selector(toggle)),
                (model.paused ? "继续记录" : "暂停记录", #selector(pause)), ("设置…", #selector(showSettings)),
            ] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "退出 Clipy", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
            status.menu = menu
            status.button?.performClick(nil)
            status.menu = nil
        } else {
            toggle()
        }
    }
    @objc private func pause() { model.paused.toggle() }
    func checkBoard() {
        guard !model.paused, sessionActive else { return }
        let board = NSPasteboard.general
        let change = board.changeCount
        guard change != lastChange else { return }
        lastChange = change
        model.boardAccess = board.accessBehavior
        guard !model.blocked else { return }
        let source = front ?? previous
        let origin = Source(id: source?.bundleIdentifier ?? "", name: source?.localizedName ?? "其他应用")
        let blacklist = Set(model.excluded)
        if let prior = previous?.bundleIdentifier, prior != origin.id && Clipboard.excluded(prior, blacklist) { return }
        do {
            defer { model.boardAccess = board.accessBehavior }
            guard let (payload, app) = try Clipboard.read(board, front: origin, exclusions: blacklist),
                board.changeCount == change
            else { return }
            let limits = model.limits
            model.mutate(keep: model.selected) { try $0.insert(payload, source: app, limits: limits) }
        } catch { model.report(error) }
    }
    @objc func toggle() {
        if model.visible { hide() } else { show() }
    }
    func position() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        else { return }
        let f = screen.visibleFrame
        let w = min(880, f.width - 24)
        let h = min(548, f.height - 24)
        panel.setFrame(
            NSRect(x: f.midX - w / 2, y: f.minY + (f.height - h) * 0.57, width: w, height: h).integral, display: true)
    }
    func show() {
        guard sessionActive else { return }
        if model.busy {
            generation += 1
            model.busy = false
        }
        preferences?.orderOut(nil)
        model.recording = false
        checkBoard()
        target = front ?? previous
        model.target = target?.localizedName ?? ""
        model.open()
        position()
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { self.model.focus += 1 }
    }
    func hide() {
        guard model.visible else { return }
        model.close()
        panel.orderOut(nil)
    }
    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        DispatchQueue.main.async {
            if !self.panel.isKeyWindow && self.panel.attachedSheet == nil && self.model.confirmDelete == nil {
                self.hide()
            }
        }
    }
    @objc func showSettings() {
        hide()
        if preferences == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 546, height: 495),
                styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = "Clipy 设置"
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            preferences = window
        }
        model.refreshPermissions()
        model.reload()
        NSApp.activate()
        preferences?.makeKeyAndOrderFront(nil)
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshPermissions()
    }
}
