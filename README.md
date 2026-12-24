# phoshor

phoshor 1.0 (phoshor.app) is a native macOS terminal using SwiftTerm and login zsh. Build with `./build.sh`, then use `open .build/phoshor.app`. The first build downloads SwiftTerm v1.99.6, Tree-sitter v0.25.10 and tree-sitter-python v0.25.0, verifies their pinned commits, fetches Prism 1.30.0 with a pinned SHA-256 checksum, and applies Assets/surface.patch and Assets/decay.patch to a local build copy. The app targets macOS 13 or later on the build host architecture. It uses ad hoc signing by default. Set SIGN_IDENTITY to an available signing identity for repeatable certificate signing. The original local.lumen.console identifier preserves preferences. The first launch migrates the old layout if a new workspace has not yet been saved.

The installed copy lives in /Applications/phoshor.app. Rebuilding leaves it untouched. For an update, quit the installed version after saving any running work, then replace it in Finder with .build/phoshor.app. Keep the old copy until the new one opens. Avoid running both versions against the same workspace.

Use Finder’s Open in phoshor service on a folder or drag a folder to the app. If a restored directory cannot be opened, phoshor starts in Home and displays a notice. Use ⌘O to select the folder again.

## Display

View → Background Opacity offers 70% (default), 85% and 100% (solid). The setting applies to all windows and is saved across launches. Only the backdrop changes. Terminal text, selections, menus and explicitly colored cells retain their contrast.

View → CRT Profile offers Classic (original), Balanced (default) and Comfort. Balanced keeps the 17 pt text and steady brightness of Comfort with 65% glow, 12% scanlines and 65% grain. It shifts more of the glow into the wider halo. Each profile remembers its own font size, glow, Soft Glow and scanline settings.

All three profiles use white phosphor on dark glass. Classic and Balanced add soft corners and a brief trace when shell text is erased with Phosphor Variation enabled. Reading Mode disables the glass effects.

The CPU, RAM and free disk meters ease between readings and hold falling peaks for 0.68 seconds. Reading Mode and macOS Reduce Motion disable meter animation and text afterglow.

## Keyboard

| Shortcut | Action |
| --- | --- |
| ⌘T | Open a tab in the active shell's local directory |
| ⌘1…9 or ⌘⇧[ and ⌘⇧] | Select a tab or move between tabs |
| ⌘D or ⌘⇧D | Split side by side or top and bottom |
| ⌘[ and ⌘] | Move between panes |
| ⌘W or ⌘⇧W | Close a pane or the entire tab |
| ⌘N | New window in the active folder |
| ⌘⌥N | Focus the current shell or restart an exited shell |
| ⌘⇧T | Reopen a closed tab and its split layout in this window |
| ⌘, | Adjust text, effects, notifications and shortcuts |
| ⌘P or ⌘O | Search projects or pick any folder |
| ⌘⇧P | Search terminal actions |
| ⌘B | Toggle the file browser |
| ⌘⇧. | Show or hide hidden files |
| ⌘⇧F | Find in Project in the file browser |
| ⌘F, ⌘G, ⌘⇧G | Find text, next match, previous match |
| ⌘↑ and ⌘↓ | Jump between prompt blocks |
| ⌘⇧A then ⌘C | Select the most recent command output and copy it |
| ⌘K | Clear scrollback and redraw an idle shell |
| ⌘Delete or ⌥Delete | Delete the command line or previous word |
| ⌘← and ⌘→ | Beginning or end of the input line |
| ⌥← and ⌥→ | Previous or next word |
| ⌃R | Incremental history search |
| ⌘+ or ⌘−, ⌘0 | Resize text or reset to 16 pt |
| ⌘⇧R | Switch reading mode on or off |

The browser follows the active local shell. Filesystem events update the list and Git markers automatically. Click the eye or press ⇧⌘. to toggle hidden files. With the file list focused, ⌘↑ goes to the parent folder at an empty prompt. Drag its divider to resize. Click a disclosure arrow to explore, or double-click a folder to change directory at an empty prompt. Drag files into the terminal to insert quoted paths. Space opens macOS Quick Look for the selected file and Escape returns focus to the shell. Double-click and Return open files inside phoshor. Use the right-click menu to open a file externally. Browsing folders and toggling the sidebar keep the current preview open. Git markers show added (A), untracked (?), modified (M) and deleted (D) files. Collapsed folders total the additions and deletions for tracked files beneath them. Expand a folder to see individual changes. Untracked files have a status marker only.

Click a modified file for a side-by-side diff (512 KiB limit). Unchanged, added and untracked text files open full-width in a read-only viewer. Deleted files show their last committed contents. The viewer supports UTF-8 files up to 2 MiB, syntax highlighting, selection, copying and ⌘F search. Click another file to switch. Escape closes an open find bar, then returns to the same running terminal. Right-click a changed file to request its diff explicitly. Command-click recognized local file locations with line numbers to use VS Code or Cursor when available.

Find in Project (⌘⇧F) searches the active local folder recursively for literal text, ignoring case. It includes tracked and non-ignored untracked files in Git. Outside Git it skips common generated directories and packages. The browser’s hidden-file preference applies. It skips symlinks, binary files and files larger than 2 MiB, and shows up to 500 matches. Use ↑ or ↓ and Return, or click a result to open the matched source line even for modified files. Escape reveals the file in the tree, then Escape again returns to the terminal.

The explorer dims ignored and generated entries and folds short, unchanged single-folder chains in Git projects. The viewer marks matching brackets and occurrences of a selected identifier. It estimates the current function or class from common declarations while scrolling. Large files above 524,288 UTF-16 units omit scope, bracket and indentation indexing. Diff rows use subdued rose and green backgrounds and emphasize individual token changes on paired lines. Very long or complex lines use line-level emphasis.

Terminal and file search share the same controls. Return and Shift-Return move between matches. Escape closes search and restores focus. Aa matches case, .* enables regular expressions, and W matches whole words. The controls wrap in narrow panes.

Command Assist appears after a short pause in local zsh. Start with `git `, `git diff --`, `docker compose `, `python3 -m ` or `npm run `. Up and Down move through the suggestions. Tab or a click inserts the selected word. Escape dismisses the list. Return submits the current command as typed. View → Command Assist toggles the menu.

The bundled descriptions cover common commands and flags. Local suggestions include installed executables, paths, Git branches, npm scripts, Python activation scripts and running Docker containers on supported local sockets. Recent commands influence ranking. The shell sends only candidate labels and descriptions to the menu. It never sends command history to an external service. Complex syntax, quoted paths, unsupported subcommands and edits away from the end of a line use normal zsh completion. This integration is for the local shell, outside foreground programs such as Codex, tmux and SSH.

With the menu closed, Up and Down search the current prefix. Right Arrow accepts a history suggestion. Tab completes a single match or opens a selection menu. Use arrows or Tab and Shift-Tab, then Return to accept or Escape to cancel. These bindings are local to the app. Shell editing shortcuts defer to foreground programs. Dropping files inserts quoted paths. Command-click the branch in the header to copy its full name.

## Sessions and local state

The dash marks the current tab. A pulsing dot means unread output. Hover for names, drag to reorder or double-click to rename. Use ⌘T to add a tab. The tab strip appears only when two or more tabs are open. A remote connection still shows its host when the strip is hidden. Each pane has its own PTY and 50,000 lines of scrollback. phoshor checks for changed layouts every second and saves windows, directories, tab order, names, focused panes, sidebar and split geometry locally. Session → Save Workspace stores a named copy. Open Workspace restores it in a separate window. Relaunch starts fresh shells. Programs, SSH connections, command output and unsent input are not restored. For local jobs that should survive a relaunch, choose Session → Persistent Shell with tmux, detach with Control-B followed by D, and reopen using the same name. Active child jobs trigger a close warning. For durable remote work, run tmux on the remote host.

### Connections

Press ⌥⌘B or choose View → Toggle Connections. Click a saved SSH alias to start OpenSSH in a new tab. The sidebar lists explicit aliases in ~/.ssh/config and leaves Include expansion and authentication to OpenSSH.

Available lists three destinations at first. Show more reveals the rest and Show less restores the short list. Click an active connection to focus its pane. Click the latency or right-click for its IP address and Disconnect. Disconnect asks for confirmation and can interrupt remote jobs. Only the panel visibility is restored on relaunch.

For connections opened from this sidebar, phoshor creates a private OpenSSH control socket. While the panel is visible it periodically runs a read-only shell command over a second channel on the same SSH transport. No extra login or remote agent is required. On Linux and macOS it displays CPU, RAM and root disk usage. Linux hosts with NVIDIA utilization readings show average GPU utilization instead of disk. The readings use /proc and nvidia-smi on Linux, top, vm_stat and sysctl on macOS, and df on both. Manually started connections and hosts without a usable monitoring channel keep a compact row. The latency reading comes from the local TCP socket via nettop and may be unavailable or reflect a proxy.

Project search uses recent folders, nearby folders and ~/Documents/Code. SSH Hosts reads literal aliases from ~/.ssh/config and prefills a command for review. Press Return to connect. The SSH indicator is a hint for simple direct invocations. A prod or production component in the alias changes the label. Verify the actual target independently.

Source and diff views share a Catppuccin Mocha palette adapted for the white CRT. Tree-sitter parses Python (.py, .pyi, .pyw). Bundled Prism grammars cover Swift, TypeScript, JSX, SQL, YAML, Dockerfiles, shell scripts and other languages. JavaScriptCore tokenizes text locally. It never evaluates project code. Unknown formats use plain text. Prism skips files over 262,144 UTF-16 units or lines over 8,192 units. The bundle includes Prism's MIT license. Individual source versions larger than 2 MiB retain monochrome text. Tree-sitter and the Python grammar are linked into the app with their MIT licenses bundled in Resources.

The active pane’s branch updates asynchronously at the prompt. Hover over the branch to read its full name. The second line shows the upstream remote and commits ahead (↑) or behind (↓). The comparison uses locally stored refs and does not fetch. Run `git fetch` to refresh remote information. File and line counts stay in the explorer. The prompt itself contains only invisible command navigation markers.

View → Phosphor Variation toggles fixed grain, local brightness differences, a wider bloom and slow drift. Drift runs only in Classic with Reduce Motion off. Reading Mode disables the effects. View offers Soft Glow, Reading Mode and an opt-in Dock bounce for background jobs observed running for at least ten seconds. The footer shows local CPU, estimated RAM use and disk space free on the home volume.

## Verification and assets

After building, run `bash Tests/check.sh && .build/test/shell-check` in a Mac desktop session. The test uses separate shell settings and skips workspace restoration.

JetBrains Mono is bundled under Assets/OFL.txt. The two-glyph subset of lucide-static 0.468.0 and the search bar’s Lucide icon paths use Assets/Lucide-LICENSE. Browser SVGs use the same Lucide license and Seti UI (Assets/Seti-LICENSE). The bundled zsh-autosuggestions v0.7.1 license is in Assets/zsh/autosuggestions-LICENSE. Regenerate the icon with `swift Assets/Icon.swift && iconutil -c icns .build/Prompt.iconset -o Assets/Prompt.icns`.

### Saturn

In a local phoshor shell, type a question at the beginning of a line and press Return.

```text
saturn What's the difference between git fetch and git pull?
```

Saturn renders Markdown inline, including lists, tables and syntax-highlighted code. Control-C cancels the request. Each question stands alone. Only the text after saturn is sent to the OpenAI API. The assistant has no tools and cannot run commands. Questions and replies remain visible in terminal scrollback. The bundled zsh hook excludes these requests from normal shell history.

Install uv if needed (`brew install uv`). The first request prepares an isolated Python environment using the bundled lockfile. Press ⌘, in phoshor, choose Saturn…, paste your [OpenAI API key](https://platform.openai.com/api-keys), and click Save. You can replace or remove it there. On the first request, phoshor reads the key from macOS Keychain and caches it in memory across tabs until quit. Replace or remove it in Settings to update the cache immediately. Only the bundled assistant receives the key through a private pipe. An exported OPENAI_API_KEY takes precedence if present. Set SATURN_MODEL to override the default gpt-6-luna. API usage may incur charges.
