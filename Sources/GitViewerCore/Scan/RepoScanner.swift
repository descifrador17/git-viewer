import Foundation

public enum RepoScanner {
    public static let skipNames: Set<String> = ["node_modules", "Pods", "Carthage", ".build", "DerivedData", "build"]

    /// Canonical paths of every repo under `root`, sorted. A directory with a `.git` entry (folder, or file for
    /// worktrees) is a repo and is not walked further; its checked-out submodules (from `.gitmodules`) are added.
    /// Hidden dirs, symlinks, packages and `skipNames` are skipped.
    public static func findRepos(in root: String, maxDepth: Int = 8) -> [String] {
        let fm = FileManager.default
        let rootURL = URL(filePath: canonicalPath(URL(filePath: root)))
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: rootURL.path(percentEncoded: false), isDirectory: &isDir), isDir.boolValue else { return [] }
        if fm.fileExists(atPath: rootURL.appending(path: ".git").path(percentEncoded: false)) {
            let repo = canonicalPath(rootURL)
            return ([repo] + submodules(of: repo)).sorted()
        }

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
                    let repo = canonicalPath(url)
                    found.append(repo)
                    found += submodules(of: repo)
                } else {
                    walk(url, depth: depth + 1)
                }
            }
        }
        walk(rootURL, depth: 1)
        return found.sorted()
    }

    /// Checked-out submodules listed in `<repo>/.gitmodules`, nested ones included. A submodule whose real path
    /// lands outside its repo (e.g. through a symlink) is ignored.
    static func submodules(of repo: String) -> [String] {
        guard let text = try? String(contentsOfFile: repo + "/.gitmodules", encoding: .utf8) else { return [] }
        return GitModules.paths(in: text).flatMap { path -> [String] in
            let dir = repo + "/" + path
            guard FileManager.default.fileExists(atPath: dir + "/.git") else { return [] }   // not checked out
            let sub = canonicalPath(URL(filePath: dir))
            guard sub.hasPrefix(repo + "/") else { return [] }
            return [sub] + submodules(of: sub)
        }
    }
}
