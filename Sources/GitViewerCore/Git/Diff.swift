import Foundation

public struct DiffLine: Hashable, Sendable {
    public enum Kind: Sendable { case context, add, del, meta }
    public let kind: Kind
    /// Without the leading +/-/space.
    public let text: String
    public let oldNo: Int?
    public let newNo: Int?
}

public struct Hunk: Hashable, Sendable {
    public let header: String
    public let lines: [DiffLine]
}

public enum FileDiff: Hashable, Sendable {
    case hunks([Hunk]), binary, tooLarge(lines: Int, bytes: Int), notice(String)
}

public enum DiffParser {
    public static let maxLines = 5_000
    public static let maxBytes = 2_000_000

    /// Parses one file's unified diff (`git diff` output).
    public static func parse(_ data: Data, force: Bool = false) -> FileDiff {
        let lineCount = data.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
        if !force && (lineCount > maxLines || data.count > maxBytes) {
            return .tooLarge(lines: lineCount, bytes: data.count)
        }
        var hunks: [Hunk] = []
        var header: String?
        var lines: [DiffLine] = []
        var old = 0, new = 0
        var binary = false, oldMode: String?, newMode: String?, createdOrDeleted = false

        func flush() {
            if let h = header { hunks.append(Hunk(header: h, lines: lines)) }
            header = nil
            lines = []
        }

        var raw = data.split(separator: 10, omittingEmptySubsequences: false)
        if raw.last?.isEmpty == true { raw.removeLast() }
        for bytes in raw {
            let line = String(decoding: bytes, as: UTF8.self)
            if line.hasPrefix("@@") {
                flush()
                header = line
                let parts = line.split(separator: " ")
                old = parts.count > 1 ? start(parts[1]) : 0
                new = parts.count > 2 ? start(parts[2]) : 0
                continue
            }
            if line.hasPrefix("diff ") { flush(); continue }
            guard header != nil else {
                if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") { binary = true }
                if line.hasPrefix("old mode ") { oldMode = String(line.dropFirst(9)) }
                if line.hasPrefix("new mode ") { newMode = String(line.dropFirst(9)) }
                if line.hasPrefix("new file mode ") || line.hasPrefix("deleted file mode ") { createdOrDeleted = true }
                continue
            }
            let text = String(line.dropFirst())
            switch line.first {
            case "+": lines.append(DiffLine(kind: .add, text: text, oldNo: nil, newNo: new)); new += 1
            case "-": lines.append(DiffLine(kind: .del, text: text, oldNo: old, newNo: nil)); old += 1
            case "\\": lines.append(DiffLine(kind: .meta, text: line, oldNo: nil, newNo: nil))
            default: lines.append(DiffLine(kind: .context, text: text, oldNo: old, newNo: new)); old += 1; new += 1
            }
        }
        flush()

        if !hunks.isEmpty { return .hunks(hunks) }
        if binary { return .binary }
        if let o = oldMode, let n = newMode { return .notice("File mode changed \(o) → \(n)") }
        if createdOrDeleted { return .notice("Empty file") }
        return .notice("No changes")
    }

    /// "-12,3" or "+1" → 12 / 1
    private static func start(_ s: Substring) -> Int {
        Int(s.dropFirst().split(separator: ",").first ?? "") ?? 0
    }
}
