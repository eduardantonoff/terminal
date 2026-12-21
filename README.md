# phoshor

phoshor 1.0 (phoshor.app) is a native macOS terminal using SwiftTerm and login zsh. Build with `./build.sh`, then use `open .build/phoshor.app`. The first build downloads SwiftTerm v1.99.6, checks its commit, and applies Assets/surface.patch to a local build copy. The app targets macOS 13 or later on the build host architecture. It uses ad hoc signing by default. Set SIGN_IDENTITY to an available signing identity for repeatable certificate signing. The original local.lumen.console identifier preserves preferences. The first launch migrates the old layout if a new workspace has not yet been saved.

The installed copy lives in /Applications/phoshor.app. Rebuilding leaves it untouched. For an update, quit the installed version after saving any running work, then replace it in Finder with .build/phoshor.app. Keep the old copy until the new one opens. Avoid running both versions against the same workspace.

Use Finder’s Open in phoshor service on a folder or drag a folder to the app. If a restored directory cannot be opened, phoshor starts in Home and displays a notice. Use ⌘O to select the folder again.

## Display

View → CRT Profile offers Classic (original), Balanced (default) and Comfort. Balanced keeps the 17 pt text and steady brightness of Comfort with 65% glow, 12% amber scanlines and 65% grain. It shifts more of the glow into the wider halo. Each profile remembers its own font size, glow, Soft Glow and scanline settings.

Reading Mode disables the glass effects and keeps the amber palette.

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

The browser follows the active local shell. Drag its divider to resize. Click a disclosure arrow to explore, or double-click a folder to change directory at an empty prompt. Drag files into the terminal to insert quoted paths. Space previews the selected file and Escape returns focus to the shell. Right-click for editor and file actions. Git markers show added or untracked (A), modified (M) and deleted (D) files.

Right-click a changed file and choose Show Git Diff for staged and working changes. The preview is capped at 512 KiB per section. Command-click recognized local file locations with line numbers to use VS Code or Cursor when available.

Search uses Return and Shift-Return to move between matches and Escape to return to the shell. Aa matches case, .* enables regular expressions, and W matches whole words. The controls wrap in narrow panes.

Up and Down search the current prefix. Right Arrow accepts a history suggestion. Tab completes a single match or opens a selection menu. Use arrows or Tab and Shift-Tab, then Return to accept or Escape to cancel. These bindings are local to the app. Shell editing shortcuts defer to foreground programs. Dropping files inserts quoted paths. Command-click the branch beside the date to copy its full name.

## Sessions and local state

Drag tabs to reorder or double-click to rename. The tab strip appears only when two or more tabs are open. A remote connection still shows its host when the strip is hidden. Each pane has its own PTY and 50,000 lines of scrollback. phoshor checks for changed layouts every second and saves windows, directories, tab order, names, focused panes, sidebar and split geometry locally. Session → Save Workspace stores a named copy. Open Workspace restores it in a separate window. Relaunch starts fresh shells. Programs, SSH connections, command output and unsent input are not restored. For local jobs that should survive a relaunch, choose Session → Persistent Shell with tmux, detach with Control-B followed by D, and reopen using the same name. Active child jobs trigger a close warning. For durable remote work, run tmux on the remote host.

Project search uses recent folders, nearby folders and ~/Documents/Code. SSH Hosts reads literal aliases from ~/.ssh/config and prefills a command for review. Press Return to connect. The SSH indicator is a hint for simple direct invocations. A prod or production component in the alias changes the label. Verify the actual target independently.

The active pane’s branch and change counts update asynchronously at the prompt. Hover over the branch to read its full name. When space permits, the locally recorded default branch of origin precedes the current branch if they differ. The header shows modified file, added line, deleted line and untracked counts in amber. Narrow windows prioritize the branch and line counts. The prompt itself contains only invisible command navigation markers.

The runner beside the clock hides in compact windows and pauses in Reading Mode or with Reduce Motion enabled. View → Phosphor Variation toggles fixed grain, local brightness differences, a wider bloom and slow drift. Drift runs only in Classic with Reduce Motion off. Reading Mode disables the effects. View offers Soft Glow, Reading Mode and an opt-in Dock bounce for background jobs observed running for at least ten seconds. The footer shows local CPU, estimated RAM use and disk space free on the home volume.

## Verification and assets

After building, run `bash Tests/check.sh && .build/test/shell-check` in a Mac desktop session. The test uses separate shell settings and skips workspace restoration.

JetBrains Mono is bundled under Assets/OFL.txt. The two-glyph subset of lucide-static 0.468.0 and the search bar’s Lucide icon paths use Assets/Lucide-LICENSE. Browser SVGs use the same Lucide license and Seti UI (Assets/Seti-LICENSE). The bundled zsh-autosuggestions v0.7.1 license is in Assets/zsh/autosuggestions-LICENSE. Regenerate the icon with `swift Assets/Icon.swift && iconutil -c icns .build/Prompt.iconset -o Assets/Prompt.icns`.
