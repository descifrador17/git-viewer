import Foundation

public enum InProgress: String, Sendable {
    case merging = "MERGING", rebasing = "REBASING", cherryPicking = "CHERRY-PICKING", reverting = "REVERTING", bisecting = "BISECTING"
}

public struct RepoSummary: Hashable, Sendable {
    public var status: RepoStatus
    public var lastSubject: String?
    public var lastDate: Date?
    public var lastFetch: Date?
    public var inProgress: InProgress?
    public var gitCommonDir: String
}

public enum HistoryScope: Hashable, Sendable {
    case all(includeRemotes: Bool), currentBranch, ref(String)
}

public enum DiffTarget: Hashable, Sendable {
    case unstaged(String), staged(path: String, orig: String?), untracked(String), conflicted(String)
    case commit(sha: String, parent: String?, path: String, orig: String?)
}

/// Every git query the app makes, for one repo. All reads, all through `GitRunner`.
public struct RepoReader: Sendable {
    public let path: String
    public let runner: GitRunner

    public init(path: String, runner: GitRunner) {
        self.path = path
        self.runner = runner
    }

    private func git(_ args: [String], ok: Set<Int32> = [0]) async throws -> GitResult {
        try await runner.run(args, in: path, okStatuses: ok)
    }

    public func status() async throws -> RepoStatus {
        StatusParser.parse(try await git(["status", "--porcelain=v2", "--branch", "--show-stash", "-z"]).stdout)
    }

    public func summary() async throws -> RepoSummary {
        async let statusCall = status()
        async let dirsCall = git(["rev-parse", "--absolute-git-dir", "--git-common-dir"])
        let status = try await statusCall
        let dirs = try await dirsCall.text.split(separator: "\n").map(String.init)
        guard dirs.count >= 2 else { throw GitError.failed(status: 0, stderr: "unexpected rev-parse output") }
        let gitDir = dirs[0]
        let commonDir = canonicalPath(URL(filePath: dirs[1].hasPrefix("/") ? dirs[1] : path + "/" + dirs[1]))

        var subject: String?, date: Date?
        if status.branch.oid != nil {
            let f = try await git(["log", "-1", "--format=%s%x00%at"]).text
                .trimmingCharacters(in: .newlines).split(separator: "\0", omittingEmptySubsequences: false)
            subject = f.first.map(String.init)
            date = f.count > 1 ? TimeInterval(f[1]).map(Date.init(timeIntervalSince1970:)) : nil
        }

        let fm = FileManager.default
        func has(_ name: String) -> Bool { fm.fileExists(atPath: gitDir + "/" + name) }
        let inProgress: InProgress? =
            has("rebase-merge") || has("rebase-apply") ? .rebasing
            : has("MERGE_HEAD") ? .merging
            : has("CHERRY_PICK_HEAD") ? .cherryPicking
            : has("REVERT_HEAD") ? .reverting
            : has("BISECT_LOG") ? .bisecting
            : nil
        let lastFetch = (try? fm.attributesOfItem(atPath: commonDir + "/FETCH_HEAD"))?[.modificationDate] as? Date
        return RepoSummary(status: status, lastSubject: subject, lastDate: date, lastFetch: lastFetch,
                           inProgress: inProgress, gitCommonDir: commonDir)
    }

    public func history(scope: HistoryScope, skip: Int, limit: Int = 500) async throws -> [Commit] {
        if case .ref = scope {} else {
            // No commits yet: `git log HEAD` would fail.
            if try await git(["rev-parse", "--verify", "--quiet", "HEAD"], ok: [0, 1]).status == 1 { return [] }
        }
        let revs: [String] = switch scope {
        case .all(true): ["--branches", "--remotes", "--tags", "HEAD"]
        case .all(false): ["--branches", "--tags", "HEAD"]
        case .currentBranch: ["HEAD"]
        case .ref(let r): [r]
        }
        let r = try await git(["log", "--date-order", "--decorate=full", "--format=\(LogParser.format)",
                               "--skip=\(skip)", "-n", "\(limit)"] + revs + ["--"])
        return LogParser.parse(r.text)
    }

    public func message(_ sha: String) async throws -> String {
        try await git(["show", "-s", "--format=%B", sha]).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Files changed by `sha` against `parent` (first parent for merges), or against nothing for a root commit.
    public func files(sha: String, parent: String?) async throws -> [FileChange] {
        let args = parent.map { ["diff-tree", "-r", "-z", "-M", "--name-status", $0, sha] }
            ?? ["diff-tree", "-r", "-z", "-M", "--name-status", "--no-commit-id", "--root", sha]
        return StatusParser.parseNameStatus(try await git(args).stdout, area: .committed)
    }

    public func diff(_ t: DiffTarget, force: Bool = false) async throws -> FileDiff {
        let plain = ["--no-color", "--no-ext-diff"]
        let r: GitResult = switch t {
        case .unstaged(let p):
            try await git(["diff"] + plain + ["-M", "--", p])
        case .staged(let p, let orig):
            try await git(["diff", "--cached"] + plain + ["-M", "--"] + [orig, p].compactMap { $0 })
        case .untracked(let p):
            try await git(["diff"] + plain + ["--no-index", "--", "/dev/null", p], ok: [0, 1])
        case .conflicted(let p):
            try await git(["diff"] + plain + ["--base", "--", p])
        case .commit(let sha, let parent?, let p, let orig):
            try await git(["diff"] + plain + ["-M", parent, sha, "--"] + [orig, p].compactMap { $0 })
        case .commit(let sha, nil, let p, _):
            try await git(["show", "--format="] + plain + ["-M", sha, "--", p])
        }
        return DiffParser.parse(r.stdout, force: force)
    }

    public func untrackedFiles(in dir: String) async throws -> [String] {
        StatusParser.nulFields(try await git(["ls-files", "--others", "--exclude-standard", "-z", "--", dir]).stdout)
    }

    public func refs() async throws -> [RefInfo] {
        RefParser.parse(try await git(["for-each-ref", "--format=\(RefParser.format)", "refs/heads", "refs/remotes", "refs/tags"]).text)
    }

    public func stashes() async throws -> [Stash] {
        StashParser.parse(try await git(["stash", "list", "--format=\(StashParser.format)"]).text)
    }
}
