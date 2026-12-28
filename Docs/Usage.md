# Using lumen

Use Finder’s Open in lumen service on a folder or drag a folder to the app. If a restored directory cannot be opened, lumen starts in Home and displays a notice. Use ⌘O to select the folder again.

## Display

View → Background Opacity offers 70% (default), 85% and 100% (solid). The setting applies to all windows and is saved across launches. Only the backdrop changes. Terminal text, selections, menus and explicitly colored cells retain their contrast.

View → CRT Profile offers Classic (original), Balanced (default) and Comfort. Balanced keeps the 17 pt text and steady brightness of Comfort with 65% glow, 12% scanlines and 65% grain. It shifts more of the glow into the wider halo. Each profile remembers its own font size, glow, Soft Glow and scanline settings.

All three profiles use white phosphor on dark glass. Classic and Balanced add soft corners and a brief trace when shell text is erased with Phosphor Variation enabled. Reading Mode disables the glass effects.

The graph at the bottom of Connections shows the last minute of local CPU usage. The trace moves smoothly between samples while the header shows the latest measured percentage. Reading Mode and Reduce Motion disable this animation. The row below shows estimated RAM in use and free space on the home volume in GB. In very short windows, the resource display hides to leave room for the lists. After you first open Connections, CPU sampling continues once a second while lumen is running, even with the sidebar closed or the window hidden. RAM and disk checks pause when no Connections panel is visible.

Scrollbars stay hidden across the workspace. Use the trackpad, mouse wheel, or keyboard to scroll.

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
| ⌘⇧F | Search text across the project |
| ⌘F, ⌘G, ⌘⇧G | Find text, next match, previous match |
| ⌘↑ and ⌘↓ | Jump between prompt blocks |
| ⌘⇧A then ⌘C | Select the most recent command output and copy it |
| ⌘K | Clear scrollback and redraw an idle shell |
| ⌘Delete or ⌥Delete | Delete the command line or previous word |
| ⌘← and ⌘→ | Beginning or end of the input line |
| ⌥← and ⌥→ | Previous or next word |
| ⌃R | Incremental history search |
| ⌘+ or ⌘−, ⌘0 | Resize text or reset to the profile default |
| ⌘⇧R | Switch reading mode on or off |

## File browser and diffs

The browser follows the active local shell. While open, it retains each tab’s file list, expanded folders, selection and scroll position. Hidden tabs collect changes for the next visit. Filesystem events update the list and Git markers automatically. Press ⇧⌘. to toggle hidden files. With the file list focused, ⌘↑ goes to the parent folder at an empty prompt. Drag its divider to resize. Click a folder row or its arrow once to expand or collapse it. Double-click a folder to change directory at an empty prompt. Drag files into the terminal to insert quoted paths. Space opens macOS Quick Look for the selected file and Escape returns focus to the shell. Double-click and Return open files inside lumen. Use the right-click menu to open a file externally. Browsing folders and toggling the sidebar keep the current preview open. Git markers show added (A), untracked (?), modified (M) and deleted (D) files. Collapsed folders total the additions and deletions for tracked files beneath them. Expand a folder to see individual changes. Untracked files have a status marker only.

Click a modified file for a side-by-side diff (512 KiB limit). Unchanged, added and untracked text files open full-width in a read-only viewer. Deleted files show their last committed contents. The viewer supports UTF-8 files up to 2 MiB, syntax highlighting, selection, copying and ⌘F search. Click another file to switch. Escape closes an open find bar, then returns to the same running terminal. Right-click a changed file to request its diff explicitly. Command-click recognized local file locations with line numbers to use VS Code or Cursor when available.

## Find and navigate

Open Project (⌘P), Command Palette (⌘⇧P), SSH Hosts, Open Workspace and Find share the lower center of the active pane. Searchable lists share the same three fixed rows as Command Assist. Use ↑ and ↓ to move one match at a time and wrap at the ends. Return chooses a result and Escape dismisses the panel. Rename Tab and Save Workspace use the same input position.

Find in Project (⌘⇧F) leaves the file tree in place and searches the active local folder recursively for literal text, ignoring case. While a query updates, the panel keeps its height and previous matches are dimmed and disabled. It includes tracked and non-ignored untracked files in Git. Outside Git it skips common generated directories and packages. The browser’s hidden-file preference applies. It skips symlinks, binary files and files larger than 2 MiB, and shows up to 500 matches. “Git error” means Git could not list the project files. Check the repository with `git status` before retrying. The app keeps ignored paths out of the search when enumeration fails. Use ↑ or ↓ and Return, or click a result to open the matched source line even for modified files. Escape reveals the file in the tree, then Escape again returns to the terminal.

The explorer shows each folder on its own row and dims ignored and generated entries. Brighter indentation guides trace the selected path. The viewer marks matching brackets and occurrences of a selected identifier. Line numbers stay beside the code as you scroll. Large files above 524,288 UTF-16 units omit bracket and indentation indexing. Diff rows use subdued rose and green backgrounds and emphasize individual token changes on paired lines. Very long or complex lines use line-level emphasis.

Terminal and file search share the same controls. ↓ or Return moves to the next match. ↑ or Shift-Return moves to the previous match. Escape closes search and restores focus. Aa matches case, .* enables regular expressions, and W matches whole words. The controls wrap in narrow panes.

## Command Assist

Local zsh highlights commands as you type. Try `git diff --stat | grep "test"`. Executables appear in gold, options in peach, quoted text in mint and unknown commands in coral. Lumen loads the bundled plugin after your own startup files and leaves them unchanged. It skips the plugin if you already use zsh-syntax-highlighting or fast-syntax-highlighting, or if you set a nonempty `NO_COLOR`. Command output, remote shells and full-screen apps control their own colors.

Command Assist shows up to three suggestions at the bottom center of the active pane after a short pause in local zsh. It moves above the input when needed. Try `ls`, `git `, `git diff --`, `docker compose `, `python3 -m ` or `npm run `. Up and Down move through all matches. Tab or a click inserts the selection. Escape dismisses the list. Return submits the current command as typed. View → Command Assist toggles the menu.

The bundled descriptions cover common commands and flags. Local suggestions include installed executables, paths, Git branches, npm scripts, Python activation scripts and running Docker containers on supported local sockets. Recent commands influence ranking. The shell sends only candidate labels and descriptions to the menu. It never sends command history to an external service. Complex syntax, quoted paths, unsupported subcommands and edits away from the end of a line use normal zsh completion. This integration is for the local shell, outside foreground programs such as Codex, tmux and SSH.

With the menu closed, Up and Down search the current prefix. Right Arrow accepts a history suggestion. Tab completes a single match or opens a selection menu. Use arrows or Tab and Shift-Tab, then Return to accept or Escape to cancel. These bindings are local to the app. Shell editing shortcuts defer to foreground programs. Dropping files inserts quoted paths.

## Sessions and local state

The dash marks the current tab. A pulsing dot means unread output. Hover for names, drag to reorder or double-click to rename. Use ⌘T to add a tab. The tab strip appears only when two or more tabs are open. Each pane has its own PTY and normally retains up to 50,000 lines of scrollback. New panes created under memory pressure start with 10,000 lines and return to the normal limit when pressure clears. Existing history is left intact.

lumen saves the layout locally when it changes and keeps the last valid snapshot as a fallback. It also checkpoints before sleep and refreshes session, file and connection state on wake. Session → Save Workspace stores a named copy. Open Workspace restores it in a separate window. A regular shell starts fresh on relaunch. No command input, terminal output or SSH login is replayed.

### Persistent local shells

Choose Session → Persistent Shell with tmux… to start or attach by name. To make new ⌘T tabs persistent, enable Session → Use tmux for New Tabs. This is off by default. Attached sessions are remembered in the workspace. Relaunch tries to attach by exact name. If the server or session is gone, the tab opens a local shell. This requires tmux in your login shell’s PATH. Persistence lasts only while the tmux server survives.

Detach with Control-B then D to return to a regular local shell. The detached job continues and can be reattached by name. Use `tmux ls` to see sessions. Active child jobs trigger a close warning. Run tmux on the remote host for durable remote work.

### Connections

Press ⌥⌘B or choose View → Toggle Connections. Click a saved SSH alias to start OpenSSH in a new tab. The sidebar lists explicit aliases in ~/.ssh/config and leaves Include expansion and authentication to OpenSSH.

Connections initially shows up to three saved destinations below any active sessions. Show more reveals the rest and Show less restores the short list. Click an active connection to focus its pane. Click the latency or right-click for its IP address and Disconnect. Disconnect asks for confirmation and can interrupt remote jobs. After a sidebar connection ends, choose Session → Reconnect SSH… from that tab to confirm a fresh login in a new tab. Reconnect uses only the original sidebar alias. Typed SSH commands and terminal titles are never used for reconnection. Relaunch restores panel visibility without logging in.

For connections opened from this sidebar, lumen creates a private OpenSSH control socket. While the panel is visible it periodically runs a read-only shell command over a second channel on the same SSH transport. No extra login or remote agent is required. On Linux and macOS it displays CPU, RAM and root disk usage. Linux hosts with NVIDIA utilization readings show average GPU utilization instead of disk. The readings use /proc and nvidia-smi on Linux, top, vm_stat and sysctl on macOS, and df on both. Manually started connections and hosts without a usable monitoring channel keep a compact row. The latency reading comes from the local TCP socket via nettop and may be unavailable or reflect a proxy.

Project search uses recent folders, nearby folders and ~/Documents/Code. SSH Hosts reads literal aliases from ~/.ssh/config and prefills a command for review. Press Return to connect. The SSH indicator is a hint for simple direct invocations. A prod or production component in the alias changes the label. Verify the actual target independently.

Source previews, diffs, Codex commands and Saturn code blocks share the Solar palette in `Assets/solar.json`. Keywords appear in bold coral, functions in gold and strings in mint. Tree-sitter parses Python (.py, .pyi, .pyw). Bundled Prism grammars cover Swift, TypeScript, JSX, SQL, YAML, Dockerfiles, shell scripts and other languages. JavaScriptCore tokenizes text locally. It never evaluates project code. Unknown formats use plain text. Prism skips files over 262,144 UTF-16 units or lines over 8,192 units. The bundle includes Prism's MIT license. Individual source versions larger than 2 MiB retain monochrome text. Tree-sitter and the Python grammar are linked into the app with their MIT licenses bundled in Resources.

File and line counts stay in the explorer. The prompt itself contains only invisible command navigation markers.

View → Phosphor Variation toggles fixed grain, local brightness differences, a wider bloom and slow drift. Drift runs only in Classic with Reduce Motion off. Reading Mode disables the effects. View offers Soft Glow, Reading Mode and an opt-in Dock bounce for background jobs observed running for at least ten seconds.

## Codex activity

Install lumen in /Applications first. From this repository, run `python3 Scripts/codex-hooks.py install` to register the six background hooks. This preserves existing hooks and saves the original hooks.json alongside it as hooks.before-lumen.json on first install. Review the lumen entries in Codex Settings → Hooks or the CLI's `/hooks` before starting a new task. Use `python3 Scripts/codex-hooks.py remove` before moving or uninstalling lumen. This removes only lumen's entries.

Open Connections with ⌥⌘B. The **REMOTE** section lists active connections and up to three available SSH hosts. **CODEX** and **MESSAGES** each show the three most recently updated entries. **Show more** expands a list. **Show less** stays below it as you scroll. When a compatible local Codex CLI is available, the sidebar restores recent conversation titles. **Recent** identifies a saved conversation with no live status. Live activity appears on the first tool call or approval request. A question without tools appears when its answer arrives. A prompt alone leaves the previous result visible. Click a project to follow its tool calls in the main pane. While the task runs, the view follows tool calls. **Approval requested** is a passive notice. Use **Open ↗** to review it in Codex. A matching result or turn end clears the notice. A denied request without a result may remain visible until the turn ends.

A softly pulsing dot beside a project means Codex is working. Reading Mode and Reduce Motion show the word **Working** instead. A steady dot marks an unread conversation in **CODEX** or **MESSAGES**. Each heading counts unread conversations, including those under **Show more**. Codex tracks new final replies during this app session. The dot clears when the reply comes into view in the focused window. Saved history and tool calls do not add to the count.

The main pane follows live commands. Long pipelines and SSH invocations can wrap at command boundaries. Right-click a command and choose **Copy Original Command** to copy its original spacing, quoting and line breaks when the privacy filter allowed the full command through. ⌘F searches the displayed text. Approvals show the original command layout.

Lumen highlights embedded scripts using the Python interpreter or a recognized destination filename for `cat` and `tee`. It formats Python locally with bundled Ruff and Swift with Apple’s swift-format when available. Other languages keep their original indentation. If formatting fails, Lumen keeps the source text. Formatting applies only to the display.

The final Markdown answer appears directly below the calls. Scroll up to review commands or load older replies in batches of 12. Click the date of an older saved reply to show or hide its commands. Scroll back to the bottom to resume following. The latest progress message can appear before the first call. Hooks determine live status because another reader may see an incomplete snapshot.

Lumen matches command results by turn and call ID. It shows exit codes and elapsed time when available. A nonzero exit can be normal for commands such as grep. Saved runs can show commands from the latest 100 stored items. Hook-only edits and approvals are not reconstructed. Click a file in an edit event to review its current Git diff, which can include changes made outside Codex. In-project file links in answers open the source. Escape returns from the file to the same session, then back to the shell.

Both Codex and Lark are read-only. Use ⌘F to search visible text, ⌘G and ⇧⌘G for adjacent matches, ⌘C to copy selected text and Escape to close Find.

Local Codex clients sharing the same Codex home can report activity. The [hooks](https://learn.chatgpt.com/docs/hooks) signal prompt submission, tool starts and results, permission requests, completion and interruption. They do not stream live stdout. The helper receives hook JSON locally and forwards filtered commands, activity summaries and the final answer over a private local socket. These include session and tool IDs, working directories and edited file names, recognized command arguments, search terms, web destinations, timing, change counts and recognized result summaries. Commands with recognized credentials, sensitive flags or URL query strings fall back to a restricted summary. The helper skips raw prompts, patch events’ bodies and raw tool output. Filtering is best effort. Inline scripts, commands, search text and final answers can still contain sensitive information. Commands and answers are limited to 131,072 Unicode scalars each. Review the pane before sharing your screen. The monitor never runs displayed commands, makes approval decisions or sends data to Saturn. It keeps up to 100 calls from the latest turn of each of 12 sessions in memory. Hooks miss events while lumen is closed, oversized payloads and tools without hook support.

Lumen opens a local [Codex App Server](https://developers.openai.com/codex/app-server/) over standard input and output. It looks for the CLI bundled with ChatGPT or Codex, then the Homebrew installations. It only requests `thread/list`, `thread/turns/list` and `thread/items/list` after initialization. The reader shuts down after 45 seconds of inactivity. If the reader is unavailable, hooks still work. Local history responses can contain prompts, reasoning or raw outputs. The reader skips those fields and keeps titles, assistant text, filtered commands and result metadata in memory. Lumen makes no separate transcript file and starts no model turns.

## Lark

Open Connections with ⌥⌘B and choose **Connect Lark…** under **MESSAGES**. Sign in with your TrendBase Feishu account in the system browser sheet. Use **Open ↗** to continue the conversation in the original chat.

The sidebar shows three recent conversations and **Show more** when available. Each refresh searches up to 12 direct messages and 12 group messages from people, including your own. Group messages do not require an @mention. Lumen groups the results by chat and keeps up to 20 recent conversations. A busy chat can fill a search page, so some conversations may be missing. Selecting a row opens up to 30 messages in the main pane while the shell keeps running. Select another row to switch chats. Escape or a second click on the selected row returns to the shell.

Four corner marks identify the open chat. Your messages appear in bubbles on the right. Swipe right on a sidebar row to reveal **Hide**, swipe all the way to hide it, or right-click the row. Hiding the active chat returns you to the shell. Hidden chats stay out of **Show more** and remain hidden across restarts. A newer message from you or anyone else in the chat brings it back without taking focus. Your own messages bring the chat back quietly and clear its unread dot. This affects only lumen. Local preferences store a hash of the account and chat IDs with a message timestamp for each hidden chat.

Each window keeps up to eight recent conversation histories in memory. When you switch, lumen shows the cached messages or the most recent inbox message immediately. It refreshes older histories in the background and opens at the newest message. Hiding a chat clears its cached history. Disconnecting clears all cached histories.

Image messages and images in rich posts appear inline in grayscale. Click an image to expand or reduce it. This display effect leaves the original image unchanged. The connector supports PNG, JPEG, GIF and WebP up to 2 MiB. lumen displays the first frame, limits source images to 40 megapixels and keeps previews in memory. Other attachment types appear as labels.

The visible inbox checks for updates every minute. The open chat refreshes every 15 seconds. Dots indicate new activity observed since the first refresh in lumen. Feishu's own read receipts are independent. Open **lumen → Settings…** (⌘,) for **Refresh**, **Banners** and **Disconnect…** under **Messages**. Banners keep inbox polling active while lumen runs in the background and show generic notifications for incoming messages without their content.

The native client uses TrendBase's hosted Feishu MCP service. The Mac stores its rotating refresh token in Keychain. Messages and sender names stay in memory. The integration sends no terminal content or project files to Feishu and does not route messages through Saturn. **Disconnect…** clears local credentials and requests revocation of this sign-in.

When the Feishu client starts, lumen requests encrypted DNS for its process. macOS uses Cloudflare DNS over HTTPS as the fallback resolver. System network settings and shell subprocesses keep their own DNS configuration.

## Saturn

In a local lumen shell, type a question at the beginning of a line and press Return.

```text
saturn What's the difference between git fetch and git pull?
```

Saturn renders Markdown inline, including lists, tables and syntax-highlighted code. Control-C cancels the request. Each question stands alone. Only the text after saturn is sent to the OpenAI API. The assistant has no tools and cannot run commands. Questions and replies remain visible in terminal scrollback. The bundled zsh hook excludes these requests from normal shell history.

Install uv if needed (`brew install uv`). The first request prepares an isolated Python environment using the bundled lockfile. Press ⌘, in lumen, choose Saturn…, paste your [OpenAI API key](https://platform.openai.com/api-keys), and click Save. You can replace or remove it there. On the first request, lumen reads the key from macOS Keychain and caches it in memory across tabs until quit. Replace or remove it in Settings to update the cache immediately. Only the bundled assistant receives the key through a private pipe. An exported OPENAI_API_KEY takes precedence if present. Set SATURN_MODEL to override the default gpt-6-luna. API usage may incur charges.
