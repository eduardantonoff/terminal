# lumen

A native macOS terminal for working with coding agents, reviewing changes and managing SSH sessions. It runs login zsh in a SwiftTerm PTY. The file browser, project search, read-only source viewer and side-by-side diffs keep code review in the same window.

[User guide and shortcuts](Docs/Usage.md) · [Code and build layout](Docs/Development.md) · [Release checklist](Docs/Release.md)

## Build locally

Use macOS with Apple Command Line Tools or Xcode. The deployment target is macOS 13. The executable targets the build Mac’s architecture. The first build fetches pinned dependencies from GitHub and npm.

```sh
./build.sh
open .build/lumen.app
```

The default build is ad hoc signed. Building leaves the installed app alone. Before trying a second copy, quit the previous one when its running jobs are safe to close. Both copies share preferences. Workspace restore brings back folders and layouts. Use tmux for jobs that need to survive a restart.

Press ⌘T for a new tab, ⌘B for the browser, ⇧⌘F for project search and ⌥⌘B for connections. Saturn is optional. See [Saturn setup and data handling](Docs/Usage.md#saturn) before using it.

Connections shows [local Codex activity and conversation history](Docs/Usage.md#codex-activity) and supports [Lark direct and group messages](Docs/Usage.md#lark) for TrendBase accounts. Both views are read-only. Open the original thread to reply or review an approval.

## Verify

The full checks also need Python 3, uv and tmux. Run from the repository root.

```sh
Scripts/verify.sh            # Build, core checks, PTY tests, mocked Saturn and bundle checks
Scripts/verify.sh --desktop  # Also exercise the macOS windows, focus and keyboard shortcuts
Scripts/package.sh --local   # Verify an extracted local zip and generate its SHA-256 checksum
```

Local archives go under `.build/packages/`. Distribution requires a separate Developer ID and notarization workflow. See [Release](Docs/Release.md).
