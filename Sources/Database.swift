import Foundation
import SQLite3

struct StoreFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct Usage {
    var count = 0, bytes = 0, protected = 0, disk = 0
    static func format(_ n: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }
}

private enum Value {
    case string(String)
    case number(Int64)
    case data(Data)
    static func int(_ value: Int) -> Self { .number(Int64(value)) }
}

private struct Row {
    let pointer: OpaquePointer
    func int(_ i: Int32) -> Int64 { sqlite3_column_int64(pointer, i) }
    func string(_ i: Int32) -> String {
        guard let start = sqlite3_column_text(pointer, i) else { return "" }
        return String(
            decoding: UnsafeBufferPointer(start: start, count: Int(sqlite3_column_bytes(pointer, i))), as: UTF8.self)
    }
    func data(_ i: Int32) -> Data {
        guard let start = sqlite3_column_blob(pointer, i) else { return Data() }
        return Data(bytes: start, count: Int(sqlite3_column_bytes(pointer, i)))
    }
}

// Confined to the history serial queue. No SwiftUI view touches SQLite.
final class Database {
    private var db: OpaquePointer?
    private let path: String
    init(path: String) throws {
        self.path = path
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            let error = failure()
            sqlite3_close(db)
            db = nil
            throw error
        }
        sqlite3_busy_timeout(db, 2000)
        try run("PRAGMA auto_vacuum=FULL")
        try run("PRAGMA foreign_keys=ON")
        try run("PRAGMA secure_delete=ON")
        try run("PRAGMA temp_store=MEMORY")
        try run(
            """
            CREATE TABLE IF NOT EXISTS clips (
                id INTEGER PRIMARY KEY AUTOINCREMENT, hash TEXT UNIQUE NOT NULL,
                kind TEXT NOT NULL, title TEXT NOT NULL, appID TEXT NOT NULL, app TEXT NOT NULL,
                stamp INTEGER NOT NULL, bytes INTEGER NOT NULL, favorite INTEGER DEFAULT 0,
                pinned INTEGER DEFAULT 0, rich INTEGER NOT NULL, search TEXT NOT NULL
            )
            """)
        try run("CREATE INDEX IF NOT EXISTS recent ON clips(pinned DESC, stamp DESC, id DESC)")
        try run("CREATE INDEX IF NOT EXISTS sizes ON clips(bytes,pinned,favorite)")
        try run(
            "CREATE TABLE IF NOT EXISTS bodies (id INTEGER PRIMARY KEY REFERENCES clips(id) ON DELETE CASCADE, body BLOB NOT NULL)"
        )
    }
    deinit { sqlite3_close(db) }
    private func failure() -> StoreFailure {
        StoreFailure(db.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库")
    }
    private func run(_ sql: String, _ values: [Value] = [], each: (Row) -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let s = statement else { throw failure() }
        defer { sqlite3_finalize(s) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let i = Int32(offset + 1)
            let code: Int32
            switch value {
            case .string(let v): code = sqlite3_bind_text(s, i, v, Int32(v.utf8.count), transient)
            case .number(let v): code = sqlite3_bind_int64(s, i, v)
            case .data(let v):
                code = v.withUnsafeBytes { sqlite3_bind_blob(s, i, $0.baseAddress, Int32($0.count), transient) }
            }
            guard code == SQLITE_OK else { throw failure() }
        }
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: each(Row(pointer: s))
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }
    private func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }
    private func stamp(_ date: Date) -> Value { .number(Int64(date.timeIntervalSince1970 * 1_000_000)) }

    func insert(_ payload: Payload, source: Source, now: Date = Date(), limits: Retention? = nil) throws {
        let encoded = try payload.encode()
        if path != ":memory:",
            let free = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeAvailableCapacityKey])
                .volumeAvailableCapacity,
            free < 256 * 1024 * 1024 + encoded.count * 2
        {
            throw StoreFailure("磁盘空间不足，已跳过本条记录。请释放空间。")
        }
        let title = payload.title
        let search =
            (String(decoding: payload.text.utf8.prefix(4096), as: UTF8.self) + " " + source.name
            + (payload.files.isEmpty ? "" : " " + title)).precomposedStringWithCanonicalMapping.lowercased()
        let kind = payload.kind
        let hash = payload.digest()
        try transaction {
            var id: Int64 = 0
            try run(
                """
                INSERT INTO clips(hash,kind,title,appID,app,stamp,bytes,rich,search)
                VALUES(?,?,?,?,?,?,?,?,?)
                ON CONFLICT(hash) DO UPDATE SET stamp=excluded.stamp, appID=excluded.appID,
                app=excluded.app, search=excluded.search, title=excluded.title, kind=excluded.kind
                RETURNING id
                """,
                [
                    .string(hash), .string(kind.rawValue), .string(title), .string(source.id), .string(source.name),
                    stamp(now), .int(encoded.count), .int(payload.rtf != nil || payload.html != nil ? 1 : 0),
                    .string(search),
                ]
            ) {
                id = $0.int(0)
            }
            try run("INSERT OR IGNORE INTO bodies VALUES(?,?)", [.number(id), .data(encoded)])
            if let limits { try prune(limits, now: now) }
        }
    }

    func rows() throws -> [Record] {
        var rows = [Record]()
        try run(
            "SELECT id,kind,title,appID,app,stamp,bytes,favorite,pinned,rich,search FROM clips ORDER BY pinned DESC,stamp DESC,id DESC"
        ) { r in
            rows.append(
                Record(
                    id: r.int(0), kind: Kind(rawValue: r.string(1)) ?? .text, title: r.string(2),
                    source: Source(id: r.string(3), name: r.string(4)),
                    time: Date(timeIntervalSince1970: Double(r.int(5)) / 1_000_000), size: Int(r.int(6)),
                    favorite: r.int(7) != 0, pinned: r.int(8) != 0, rich: r.int(9) != 0, index: r.string(10)))
        }
        return rows
    }
    func payload(_ id: Int64) throws -> Payload {
        var data: Data?
        try run("SELECT body FROM bodies WHERE id=?", [.number(id)]) { data = $0.data(0) }
        guard let data else { throw StoreFailure("记录已被清理") }
        return try Payload.decode(data)
    }
    enum Action { case favorite, pin, delete }
    func change(_ id: Int64, _ action: Action) throws {
        let sql: String
        switch action {
        case .favorite: sql = "UPDATE clips SET favorite=1-favorite"
        case .pin: sql = "UPDATE clips SET pinned=1-pinned"
        case .delete: sql = "DELETE FROM clips"
        }
        try run(sql + " WHERE id=?", [.number(id)])
    }
    func usage() throws -> Usage {
        var u = Usage()
        try run("SELECT COUNT(*), SUM(bytes), SUM(CASE WHEN pinned OR favorite THEN bytes ELSE 0 END) FROM clips") {
            u.count = Int($0.int(0))
            u.bytes = Int($0.int(1))
            u.protected = Int($0.int(2))
        }
        u.disk = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        return u
    }
    func clear(all: Bool) throws {
        try run("DELETE FROM clips" + (all ? "" : " WHERE pinned=0 AND favorite=0"))
    }
    func clean(_ limits: Retention, now: Date = Date()) throws {
        try transaction { try prune(limits, now: now) }
    }
    private func prune(_ limits: Retention, now: Date) throws {
        if limits.days > 0 {
            try run(
                "DELETE FROM clips WHERE pinned=0 AND favorite=0 AND stamp < ?",
                [stamp(now.addingTimeInterval(-Double(limits.days) * 86400))])
        }
        let usage = try usage()
        guard usage.bytes > limits.bytes || usage.count > limits.count else { return }
        var bytes = usage.bytes
        var count = usage.count
        var cutoff: (Int64, Int64)?
        try run("SELECT stamp,id,bytes FROM clips WHERE pinned=0 AND favorite=0 ORDER BY stamp,id") { r in
            if count > limits.count || bytes > limits.bytes {
                count -= 1
                bytes -= Int(r.int(2))
                cutoff = (r.int(0), r.int(1))
            }
        }
        if let (time, id) = cutoff {
            try run(
                "DELETE FROM clips WHERE pinned=0 AND favorite=0 AND (stamp,id) <= (?,?)", [.number(time), .number(id)])
        }
    }
}
