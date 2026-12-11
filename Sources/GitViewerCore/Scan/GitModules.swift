import Foundation

/// Reads submodule paths from a `.gitmodules` file (git-config syntax). A plain file read: no `git submodule`.
public enum GitModules {
    /// `path = …` values, in file order. Paths that are absolute or climb out with `..` are dropped.
    public static func paths(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), !line.hasPrefix(";"), let eq = line.firstIndex(of: "="),
                  line[..<eq].trimmingCharacters(in: .whitespaces).lowercased() == "path" else { return nil }
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }
            guard !value.isEmpty, !value.hasPrefix("/"), !value.split(separator: "/").contains("..") else { return nil }
            return value
        }
    }
}
