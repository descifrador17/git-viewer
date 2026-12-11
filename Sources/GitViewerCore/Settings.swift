import Foundation

/// App-only state. Aliases live here, never on disk next to the repos.
/// `@unchecked`: UserDefaults is documented thread-safe but not marked Sendable.
public struct Settings: @unchecked Sendable {
    let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var roots: [String] {
        get { defaults.stringArray(forKey: "roots") ?? [] }
        nonmutating set { defaults.set(newValue, forKey: "roots") }
    }

    public func alias(for path: String) -> String? {
        (defaults.dictionary(forKey: "aliases") as? [String: String])?[path]
    }

    /// Empty or whitespace-only clears the alias.
    public func setAlias(_ alias: String?, for path: String) {
        var all = defaults.dictionary(forKey: "aliases") as? [String: String] ?? [:]
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        all[path] = trimmed.isEmpty ? nil : trimmed
        defaults.set(all, forKey: "aliases")
    }

    /// Folders the user collapsed. Stored this way round so newly found folders show open.
    public var collapsed: Set<String> {
        get { Set(defaults.stringArray(forKey: "collapsed") ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: "collapsed") }
    }

    /// Folders and repos pinned to the top of their list.
    public var pinned: Set<String> {
        get { Set(defaults.stringArray(forKey: "pinned") ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: "pinned") }
    }

    public var selection: String? {
        get { defaults.string(forKey: "selection") }
        nonmutating set { defaults.set(newValue, forKey: "selection") }
    }
}
