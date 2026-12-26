import ServiceManagement
import SwiftUI

final class History {
    let queue = DispatchQueue(label: "Clipy.history", qos: .userInitiated)
    private var database: Database?
    let location: URL
    init(directory: URL? = nil) {
        location =
            directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.whw.Clipy", isDirectory: true)
    }
    func submit<T>(
        _ work: @escaping (Database) throws -> T, completion: @escaping @MainActor (Result<T, Error>) -> Void
    ) {
        queue.async { [self] in
            let result = Result {
                if database == nil {
                    try FileManager.default.createDirectory(
                        at: location, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    var directory = location
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try? directory.setResourceValues(values)
                    database = try Database(path: location.appendingPathComponent("History.sqlite3").path)
                }
                return try work(database!)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

struct Preview {
    let id: Int64
    let text: String
    let image: CGImage?
    let files: [String]
    let rtf: Data?
    let length: Int
    init(_ id: Int64, _ body: Payload, kind: Kind) {
        self.id = id
        files = body.files
        image = body.image.flatMap { Clipboard.thumbnail($0) }
        rtf = (body.rtf?.count ?? 0) < 512000 ? body.rtf : nil
        length = body.text.count
        let value = kind == .json ? Detect.json(body.text, pretty: true) ?? body.text : body.text
        let truncated = value.prefix(kind == .link ? 32768 : 16000)
        text = String(truncated) + (truncated.endIndex == value.endIndex ? "" : "\n…")
    }
}

@MainActor
final class Model: ObservableObject {
    let history: History
    init(history: History = History()) { self.history = history }
    var presentSettings = {}
    var dismiss = {}
    var perform: ([Int64], Bool, Bool) -> Void = { _, _, _ in }
    var copyString: (String) -> Void = { _ in }
    var register: (Shortcut) -> Bool = { _ in false }
    var pauseChanged = {}
    private let defaults = UserDefaults.standard
    @Published var shortcut = Shortcut.saved
    @Published var shortcutError = ""
    @Published var paused = UserDefaults.standard.bool(forKey: "paused") {
        didSet {
            defaults.set(paused, forKey: "paused")
            pauseChanged()
        }
    }
    @Published var excluded = UserDefaults.standard.stringArray(forKey: "excluded") ?? [] {
        didSet { defaults.set(excluded, forKey: "excluded") }
    }
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var loginMessage = ""
    enum PasteIssue { case permission, target }
    @Published var pasteIssue: PasteIssue?
    @Published var permission = PasteEvent.allowed
    @Published var boardAccess = NSPasteboard.general.accessBehavior
    @Published var usage = Usage()
    @Published var notice = ""
    @Published var fault = ""
    @Published var target = ""
    @Published var query = Query() { didSet { if oldValue != query { search(keep: nil) } } }
    @Published var rows: [Record] = []
    @Published var selected: Int64? {
        didSet {
            if selected != oldValue {
                preview = nil
                loadPreview()
            }
        }
    }
    @Published var preview: Preview?
    @Published var queue: [Int64] = []
    @Published var visible = false
    @Published var loading = false
    @Published var focus = 0
    @Published var busy = false
    @Published var confirmDelete: Record?
    @Published var recording = false
    private var all: [Record] = []
    private var searchTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var revision = 0
    private var fetching = false
    var current: Record? { rows.first { $0.id == selected } }
    var limits: Retention {
        Retention(
            days: defaults.integer(forKey: "days"), count: defaults.integer(forKey: "count"),
            bytes: defaults.integer(forKey: "mb") * 1024 * 1024)
    }
    var blocked: Bool { boardAccess == .alwaysDeny || boardAccess == .ask }
    func refreshPermissions() {
        permission = PasteEvent.allowed
        if permission && pasteIssue == .permission { pasteIssue = nil }
        boardAccess = NSPasteboard.general.accessBehavior
        login = SMAppService.mainApp.status == .enabled
    }
    func loginToggle(_ value: Bool) {
        loginMessage = ""
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval {
                loginMessage = "请在系统设置中允许 Clipy 登录时打开。"
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch { loginMessage = "请将 Clipy 放入“应用程序”再试。 " + error.localizedDescription }
        refreshPermissions()
    }
    func updateShortcut(_ value: Shortcut) {
        if register(value) {
            shortcut = value
            shortcutError = ""
        } else {
            shortcutError = "快捷键不可用，请尝试其他组合。"
        }
        recording = false
    }
    func showNotice(_ value: String) {
        noticeTask?.cancel()
        notice = value
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { notice = "" }
        }
    }
    func report(_ error: Error) {
        fault = error.localizedDescription
        loading = false
    }
    func open() {
        refreshPermissions()
        visible = true
        focus += 1
        loading = true
        reload()
    }
    func close() {
        visible = false
        fetching = false
        revision += 1
        searchTask?.cancel()
        previewTask?.cancel()
        all = []
        rows = []
        selected = nil
        queue = []
        query = Query()
        notice = ""
        pasteIssue = nil
        confirmDelete = nil
    }
    func reload(keep: Int64? = nil) {
        revision += 1
        let version = revision
        let fetch = visible
        fetching = visible && all.isEmpty
        history.submit({ db in (try db.usage(), fetch ? try db.rows() : []) }) { [self] result in
            guard revision == version else { return }
            fetching = false
            do {
                (usage, all) = try result.get()
                fault = ""
                if visible {
                    if !queue.isEmpty {
                        let valid = Set(all.map(\.id))
                        queue.removeAll { !valid.contains($0) }
                    }
                    search(keep: keep)
                }
            } catch { report(error) }
        }
    }
    func search(keep: Int64?) {
        searchTask?.cancel()
        guard visible && !fetching else { return }
        let q = query
        let source = all
        if q.term.isEmpty && !q.favorites && q.kind == nil {
            apply(source, keep: keep)
            return
        }
        loading = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) { q.results(source) }.value
            guard !Task.isCancelled else { return }
            apply(result, keep: keep)
        }
    }
    private func apply(_ result: [Record], keep: Int64?) {
        rows = result
        selected = keep.flatMap { id in result.contains { $0.id == id } ? id : nil } ?? result.first?.id
        loading = false
    }
    func move(_ by: Int) {
        guard !rows.isEmpty else { return }
        let offset = (rows.firstIndex { $0.id == selected } ?? 0) + by
        selected = rows[min(rows.count - 1, max(0, offset))].id
    }
    func toggleQueue() {
        guard !loading, let selected else { return }
        if let i = queue.firstIndex(of: selected) {
            queue.remove(at: i)
        } else {
            queue.append(selected)
            move(1)
        }
    }
    func canDeliver(copyOnly: Bool, targetAvailable: Bool) -> Bool {
        pasteIssue = nil
        if copyOnly { return true }
        guard permission else {
            pasteIssue = .permission
            return false
        }
        guard targetAvailable else {
            pasteIssue = .target
            return false
        }
        return true
    }
    func requestPasteAccess() {
        if !PasteEvent.allowed { _ = CGRequestPostEventAccess() }
        refreshPermissions()
        if !permission,
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        {
            NSWorkspace.shared.open(url)
        }
    }
    func deliver(plain: Bool = false, copy: Bool = false, single: Bool = false) {
        guard !loading && !busy else { return }
        let ids = single || copy || queue.isEmpty ? [selected].compactMap { $0 } : queue
        guard !ids.isEmpty else { return }
        if plain && all.contains(where: { $0.kind == .image && ids.contains($0.id) }) {
            showNotice("图片无法转为纯文本")
            return
        }
        perform(ids, plain, copy)
    }
    func loadPreview() {
        previewTask?.cancel()
        guard let row = current else { return }
        previewTask = Task {
            try? await Task.sleep(for: .milliseconds(32))
            guard !Task.isCancelled else { return }
            history.submit({ db in Preview(row.id, try db.payload(row.id), kind: row.kind) }) { [self] result in
                guard selected == row.id else { return }
                do { preview = try result.get() } catch { report(error) }
            }
        }
    }
    func mutate(keep: Int64? = nil, _ action: @escaping (Database) throws -> Void) {
        history.submit(action) { [self] result in
            do {
                try result.get()
                reload(keep: keep)
            } catch { report(error) }
        }
    }
    func clean() {
        let l = limits
        mutate(keep: selected) { try $0.clean(l) }
    }
    func change(_ action: Database.Action, id: Int64? = nil) {
        guard !loading, let key = id ?? selected else { return }
        var keep: Int64? = key
        if action == .delete, let i = rows.firstIndex(where: { $0.id == key }) {
            let next = i + 1 < rows.count ? i + 1 : i - 1
            keep = next >= 0 ? rows[next].id : nil
        }
        mutate(keep: keep) { try $0.change(key, action) }
    }
    func transform(_ conversion: @escaping (Payload) -> String?) {
        guard let id = selected else { return }
        history.submit({ db in conversion(try db.payload(id)) }) { [self] result in
            guard visible && selected == id else { return }
            if let text = try? result.get() { copyString(text) } else { showNotice("无法转换此记录") }
        }
    }
}
