import CryptoKit
import Foundation

enum Kind: String, CaseIterable, Codable {
    case text, rich, link, image, file, code, json, color
    var title: String {
        switch self {
        case .text: return "文本"
        case .rich: return "富文本"
        case .link: return "链接"
        case .image: return "图片"
        case .file: return "文件"
        case .code: return "代码"
        case .json: return "JSON"
        case .color: return "颜色"
        }
    }
    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .rich: return "textformat"
        case .link: return "link"
        case .image: return "photo"
        case .file: return "folder.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .json: return "curlybraces"
        case .color: return "paintpalette"
        }
    }
}

struct Swatch: Equatable {
    var r, g, b, a: Int
    var hex: String {
        String(format: "#%02X%02X%02X", r, g, b) + (a == 255 ? "" : String(format: "%02X", a))
    }
    var rgb: String {
        if a == 255 { return "rgb(\(r), \(g), \(b))" }
        return "rgba(\(r), \(g), \(b), \(String(format: "%.3f", Double(a)/255)))"
    }
    init?(_ input: String) {
        let s = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") {
            var digits = String(s.dropFirst())
            guard [3, 4, 6, 8].contains(digits.count), digits.allSatisfy(\.isHexDigit) else { return nil }
            if digits.count < 5 { digits = digits.map { "\($0)\($0)" }.joined() }
            if digits.count == 6 { digits += "ff" }
            guard let n = Int(digits, radix: 16) else { return nil }
            (r, g, b, a) = (n >> 24, n >> 16 & 255, n >> 8 & 255, n & 255)
        } else {
            let hasAlpha = s.hasPrefix("rgba(")
            guard hasAlpha || s.hasPrefix("rgb("), s.last == ")" else { return nil }
            let parts = s.dropFirst(hasAlpha ? 5 : 4).dropLast().split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let c = parts.prefix(3).compactMap(Int.init)
            guard parts.count == (hasAlpha ? 4 : 3), c.count == 3, c.allSatisfy({ (0...255).contains($0) }),
                let alpha = Double(hasAlpha ? parts[3] : "1"), (0...1).contains(alpha)
            else { return nil }
            (r, g, b, a) = (c[0], c[1], c[2], Int((255 * alpha).rounded()))
        }
    }
}

enum Detect {
    static func webURL(_ text: String) -> URL? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.utf8.count < 32768, !s.contains(where: \.isWhitespace),
            let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
            let host = u.host, !host.isEmpty
        else { return nil }
        return u
    }
    static func json(_ s: String, pretty: Bool) -> String? {
        guard s.utf8.count <= 4_194_304, let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)),
            let data = try? JSONSerialization.data(
                withJSONObject: o,
                options: pretty ? [.prettyPrinted, .withoutEscapingSlashes] : [.withoutEscapingSlashes])
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
    static func kind(_ raw: String, rich: Bool = false) -> Kind {
        let s = String(raw.prefix(4096)).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.utf8.count < 128, Swatch(s) != nil { return .color }
        if raw.utf8.count < 32768, webURL(raw) != nil { return .link }
        if s.first == "{" || s.first == "[" {
            if raw.utf8.count <= 4_194_304, (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) != nil {
                return .json
            }
        }
        if s.range(
            of:
                #"(?im)^\s*(?:(?:public |private |static |async |export )*(?:func|def|function|struct|class|enum|interface|import|package|const|var|let|fn|return|from|using)\s+[\w{(]|#(?:include|!/)\S*|(?:select|insert into|update|create table)\s+.+\s+(?:from|values|set|where)\b|(?:if|while|for)\s*\(|(?:console\.log|print|printf|println)\s*\(|<\w+[^>]*>.*</\w+>|\w+\s*[:=]\s*.+[;{]|.*=>\s*[{(\w])"#,
            options: .regularExpression) != nil
        {
            return .code
        }
        return rich ? .rich : .text
    }
}

// Retain original representations. Search metadata never decodes the binary payload.
struct Payload: Codable, Equatable {
    var text: String
    var files: [String] = []
    var image: Data?
    var imageType: String?
    var rtf: Data?
    var html: Data?
    var link: String?
    var kind: Kind {
        if !files.isEmpty { return .file }
        if image != nil { return .image }
        return Detect.kind(text, rich: rtf != nil || html != nil)
    }
    var title: String {
        if let first = files.first {
            let name = URL(string: first)?.lastPathComponent ?? first
            return files.count > 1 ? "\(name) 等 \(files.count) 个文件" : name
        }
        let head = text.prefix(260).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return head.isEmpty ? (image == nil ? "空白字符" : "图片") : head
    }
    func encode() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }
    static func decode(_ data: Data) throws -> Self {
        try PropertyListDecoder().decode(Self.self, from: data)
    }
    func digest() -> String {
        var h = SHA256()
        func push(_ bytes: Data?) {
            var length = Int64(bytes?.count ?? -1).littleEndian
            withUnsafeBytes(of: &length) { h.update(bufferPointer: $0) }
            if let bytes { h.update(data: bytes) }
        }
        push(Data(text.utf8))
        for field in [image, rtf, html, link.map { Data($0.utf8) }] { push(field) }
        for file in files { push(Data(file.utf8)) }
        return Data(h.finalize()).base64EncodedString()
    }
}

struct Source: Equatable {
    var id: String
    var name: String
}

struct Record: Identifiable, Equatable {
    let id: Int64
    let kind: Kind
    let title: String
    let source: Source
    let time: Date
    let size: Int
    let favorite: Bool
    let pinned: Bool
    let rich: Bool
    let index: String
}

struct Query: Equatable {
    var term = ""
    var kind: Kind?
    var favorites = false

    private struct Word {
        let bytes: [UInt8]
        let scalars: [Unicode.Scalar]
        let numeric: Bool
        init(_ word: Substring) {
            bytes = Array(word.utf8)
            scalars = Array(word.unicodeScalars)
            numeric = word.allSatisfy(\.isNumber)
        }
        // Exact byte comparison is safe on valid UTF-8. Fuzzy matching
        // advances by full scalars, never by partial multibyte characters.
        func matches(_ text: String) -> Int {
            let exact =
                text.utf8.withContiguousStorageIfAvailable { buf in
                    bytes.withUnsafeBytes { needle in
                        buf.count >= bytes.count
                            && memmem(buf.baseAddress!, buf.count, needle.baseAddress!, bytes.count) != nil
                    }
                } ?? text.contains(String(decoding: bytes, as: UTF8.self))
            if exact { return 2 }
            guard scalars.count > 1, !numeric else { return 0 }
            var i = 0
            if bytes.count == scalars.count {
                for b in text.utf8 where b == bytes[i] {
                    i += 1
                    if i == bytes.count { return 1 }
                }
            } else {
                for c in text.unicodeScalars where c == scalars[i] {
                    i += 1
                    if i == scalars.count { return 1 }
                }
            }
            return 0
        }
    }
    func results(_ rows: [Record]) -> [Record] {
        let words = term.precomposedStringWithCanonicalMapping.lowercased().split(whereSeparator: \.isWhitespace).map(
            Word.init)
        if words.isEmpty && kind == nil && !favorites { return rows }
        var exact = [Record]()
        var fuzzy = [Record]()
        outer: for row in rows {
            if favorites && !row.favorite { continue }
            if let k = kind, k != row.kind && !(k == .rich && row.rich) { continue }
            var contiguous = true
            for word in words {
                switch word.matches(row.index) {
                case 0: continue outer
                case 1: contiguous = false
                default: break
                }
            }
            if contiguous { exact.append(row) } else { fuzzy.append(row) }
        }
        return exact + fuzzy
    }
}

struct Retention {
    var days = 90
    var count = 20000
    var bytes = 512 * 1024 * 1024
}
