# GitViewer

A fast, **read-only** git viewer for macOS. Point it at the folders where you keep your code, and it lists every repository inside them in one window. Each repo shows its changes, history graph, branches and stashes. It's built for people who keep several clones of the same repos and want to see them all at a glance.

![History with the commit graph, uncommitted changes and a selected commit](screenshots/history.png)

## Features

- **Every repo in one sidebar.** GitViewer shows a folder tree of all git repositories under the folders you add.
  - Submodules are nested under their parent, including submodules of submodules.
  - Badges show the current branch, the number of changed files, and how far you are ahead of or behind the remote.
- **Aliases and pins.** Rename any folder or repo inside the app; the real folder on disk is never renamed. Pin items to keep them at the top of their list.
- **History.** A commit graph with branches, merges, tags and remote branches.
  - Uncommitted changes appear as the top row, with a line down to your current commit.
  - Selecting a commit shows its message, its files and their diffs.
- **Changes.** Lists staged, unstaged, untracked and conflicted files, with a diff for each.
- **Branches and stashes.** Shows local and remote branches and tags. Stashes show their files and diffs.
- **Live updates.** Repos refresh as files change on disk, including commits you make in other tools.
- **Built-in terminal.** A terminal panel opens at the selected repo, and you can keep several tabs. The app never changes your repos itself, so the terminal is how you do that.

GitViewer never writes to your repositories. It only runs a fixed list of read-only git commands, and it sets `GIT_OPTIONAL_LOCKS=0` so even `git status` never rewrites the index.

![Changes: staged, unstaged and untracked files with a diff](screenshots/changes.png)

## Requirements

- macOS 26 or later
- Xcode 26 or its Command Line Tools, which provide Swift 6.2 and `git`

## Build

```sh
git clone https://github.com/descifrador17/git-viewer.git
cd git-viewer
scripts/bundle.sh          # builds build/GitViewer.app
open build/GitViewer.app
```

To install it, drag `build/GitViewer.app` into `/Applications`.

`scripts/bundle.sh` makes a release build, wraps it in an app bundle with its icon, and code-signs it. It picks the signing identity in this order:

1. `SIGN_IDENTITY`, if you set it.
2. Otherwise, the first "Apple Development" certificate in your keychain.
3. Otherwise, ad-hoc signing.

With a stable identity, macOS asks for access to your folders once rather than after every rebuild.

```sh
SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" scripts/bundle.sh
```

For development:

```sh
swift build    # debug build
swift test     # unit tests for GitViewerCore
```

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘O | Add folder |
| ⌘R | Refresh |
| ⌘F | Filter the sidebar |
| ⌘1 – ⌘4 | History, Changes, Branches, Stashes |
| ⌃\` | Show or hide the terminal |
| ⌃⇧\` | New terminal tab |

## Where settings are stored

The folders you add, aliases, pins and the sidebar state are stored with `UserDefaults` in the domain `dev.local.gitviewer` (`~/Library/Preferences/dev.local.gitviewer.plist`). Nothing is written next to your repos. Uninstaller tools such as CleanMyMac delete this file when you delete the app.

## Project layout

- `Sources/GitViewerCore`: the core logic, with unit tests. It covers the read-only git runner, the parsers for status, log, refs and diffs, the commit graph layout, repo and submodule scanning, and file watching.
- `Sources/GitViewer`: the SwiftUI app.
- `Tests/GitViewerCoreTests`: the unit tests.
- `scripts/bundle.sh`: builds and signs the `.app`.

The terminal uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT).
