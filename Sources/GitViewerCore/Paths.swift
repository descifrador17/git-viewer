import Foundation

/// The one spelling of a path the app stores or compares: the real path, as FSEvents reports it
/// (`/private/var/...`, which `resolvingSymlinksInPath()` would shorten to `/var/...`).
/// Paths that don't exist are only standardized.
public func canonicalPath(_ url: URL) -> String {
    var p = url.standardizedFileURL.path(percentEncoded: false)
    if let real = realpath(p, nil) {
        p = String(cString: real)
        free(real)
    }
    if p.count > 1 && p.hasSuffix("/") { p.removeLast() }
    return p
}
