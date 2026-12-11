import Foundation

public enum RepoScanner {
    public static let skipNames: Set<String> = ["node_modules", "Pods", "Carthage", ".build", "DerivedData", "build"]

    /// Canonical paths of every repo under `root`, sorted. A directory with a `.git` entry (folder, or file for
    /// worktrees) is a repo and is not descended into. Hidden dirs, symlinks, packages and `skipNames` are skipped.
    public static func findRepos(in root: String, maxDepth: Int = 8) -> [String] {
        let fm = FileManager.default
        let rootURL = URL(filePath: canonicalPath(URL(filePath: root)))
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: rootURL.path(percentEncoded: false), isDirectory: &isDir), isDir.boolValue else { return [] }
        if fm.fileExists(atPath: rootURL.appending(path: ".git").path(percentEncoded: false)) { return [canonicalPath(rootURL)] }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        var found: [String] = []
        func walk(_ dir: URL, depth: Int) {
            guard depth <= maxDepth,
                  let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            else { return }
            for url in items {
                guard let v = try? url.resourceValues(forKeys: Set(keys)),
                      v.isDirectory == true, v.isSymbolicLink != true, v.isPackage != true,
                      !skipNames.contains(url.lastPathComponent) else { continue }
                if fm.fileExists(atPath: url.appending(path: ".git").path(percentEncoded: false)) {
                    found.append(canonicalPath(url))
                } else {
                    walk(url, depth: depth + 1)
                }
            }
        }
        walk(rootURL, depth: 1)
        return found.sorted()
    }
}
