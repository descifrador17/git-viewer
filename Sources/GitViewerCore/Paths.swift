import Foundation

/// The one spelling of a path the app stores or compares (FSEvents reports /private/var for /var).
public func canonicalPath(_ url: URL) -> String {
    var p = url.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
    if p.count > 1 && p.hasSuffix("/") { p.removeLast() }
    return p
}
