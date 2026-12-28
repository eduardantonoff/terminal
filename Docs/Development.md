# Working on lumen

## Source map

| Directory | Responsibility |
| --- | --- |
| `Sources/App` | App startup, menus, window routing, workspace snapshots, tabs, panes and preferences |
| `Sources/Terminal` | SwiftTerm view, PTY lifecycle, shell environment and Command Assist |
| `Sources/Browser` | Directory snapshots, filesystem subscriptions, Git state and file actions |
| `Sources/Viewer` | Text layout, syntax highlighting, source search and diff rendering |
| `Sources/Panels` | Shared panel layout, keyboard navigation, pickers and project search |
| `Sources/Connections` | SSH aliases, connection state, networking and remote meters |
| `Sources/Codex` | Local hooks, private socket, read-only App Server history, progress and command results |
| `Sources/Feishu` | Native OAuth sign-in, authenticated MCP calls, message grouping and sidebar conversations |
| `Sources/Display` | Phosphor effects, local system sampling and meter display |
| `Sources/Saturn` | Keychain access, private session socket, helper process and prompt display |
| `Sources/Support` | Shared Keychain storage, bounded text reads and subprocess execution |
| `Integrations/SwiftTerm` | SwiftTerm extension and patches applied to generated copies |
| `Assets` | App metadata, fonts, icons, shell scripts, syntax resources and the locked Python agent |
| `Scripts` | Compilation, dependency preparation, verification and packaging |
| `Tests` | Core checks, desktop smoke tests, benchmark and PTY fixtures |

Keep application Swift files one level below `Sources`. Both compilers use the same source list. Put SwiftTerm internals in the integration layer, which compiles with its module. Keep AppKit updates on the main thread. Use cancellable work for repository scans and reject results after the owning tab or query changes.

## Build inputs

`build.sh` serializes compilation with macOS lockf. The test and app builds share the pinned SwiftTerm library, generated sources, C objects, fonts and shell resources. SwiftTerm v1.99.6 and the tree-sitter v0.25.10 and tree-sitter-python v0.25.0 checkouts are checked against commit IDs. The build verifies SHA-256 checksums for Prism 1.30.0, zsh-syntax-highlighting 0.8.0 and Ruff 0.17.1. `Scripts/ruff.sh` extracts the matching macOS executable and license. The release build signs the helper before signing the app. `Scripts/highlighting.sh` generates the zsh styles from `Assets/solar.json`. Changing the SwiftTerm patches, bridge, build flags, compiler, target or SDK invalidates the library cache.

Update the tag and commit together in `Scripts/swiftterm.sh` or `Scripts/syntax.sh`. Review all three patches against the new upstream source. Update the URL, checksum and grammar list together in `Scripts/grammars.sh`. Keep the Python dependency lock beside `Assets/Saturn/saturn.py`. A clean checkout is the baseline for a release build. Keep your own backups out of the build inputs.

The bundle ID `local.lumen.console` and existing Keychain service preserve upgrades. Changing either requires an explicit migration. Keep credentials and signing material outside the checkout. Use the system Keychain for Saturn when possible. An exported API key is inherited by child shells.

## Targeted checks

```sh
./build.sh --tests
.build/test/shell-check --core
.build/test/shell-check
python3 Tests/saturn_shell.py
python3 Tests/persistence.py
./build.sh --benchmark
.build/test/benchmark
xcrun swift-format lint --strict -r Sources Tests Integrations/SwiftTerm
```

The core checks use temporary Git repositories. The desktop tests and benchmark require a logged-in Mac desktop. They use private Find and selection pasteboards, keep generated shell history in memory, skip workspace restoration and leave the Saturn listener off. The tmux test uses a private server and temporary home. Saturn rendering and SDK checks use a mocked HTTP transport. The optional Keychain test runs only with `LUMEN_TEST_KEYCHAIN=1 .build/test/shell-check` and uses a temporary service.

The benchmark records tab selection and Core Animation submission for two and eight tabs. Its input measurement stops at parsed PTY echo. Physical display latency and a long-running workload need separate measurement.

## Assets and notices

Regenerate the app icon with `swift Assets/Icon.swift && iconutil -c icns .build/lumen.iconset -o Assets/lumen.icns`. JetBrains Mono ships with its OFL notice. The search chevrons and file icons use the Lucide and Seti notices. The build bundles notices for SwiftTerm, both Tree-sitter projects, Prism, Ruff, zsh-autosuggestions and zsh-syntax-highlighting. Keep these notices with distributed copies.
