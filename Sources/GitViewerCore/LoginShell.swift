import Foundation

/// The user's shell for the terminal panel, launched as a login shell (argv[0] starts with "-")
/// so prompt, aliases and PATH match Terminal.app.
public enum LoginShell {
    public static func resolve() -> (path: String, argv0: String) {
        let passwd = getpwuid(getuid()).flatMap { $0.pointee.pw_shell }.map { String(cString: $0) }
        return resolve(candidates: [passwd, ProcessInfo.processInfo.environment["SHELL"]])
    }

    /// First candidate that is an absolute path to an executable, else /bin/zsh.
    public static func resolve(candidates: [String?]) -> (path: String, argv0: String) {
        let path = candidates.compactMap { $0 }
            .first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) } ?? "/bin/zsh"
        return (path, "-" + (path as NSString).lastPathComponent)
    }
}
