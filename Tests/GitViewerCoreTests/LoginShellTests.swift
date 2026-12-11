import Foundation
import Testing
@testable import GitViewerCore

@Suite struct LoginShellTests {
    @Test func picksFirstExecutable() {
        #expect(LoginShell.resolve(candidates: [nil, "/nope/shell", "/bin/bash"]) == ("/bin/bash", "-bash"))
    }

    @Test func resolveFallsBack() {
        #expect(LoginShell.resolve(candidates: ["relative/sh", "", nil]) == ("/bin/zsh", "-zsh"))
    }

    @Test func systemShellIsLoginShell() {
        let s = LoginShell.resolve()
        #expect(s.path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: s.path) && s.argv0.hasPrefix("-"))
    }
}
