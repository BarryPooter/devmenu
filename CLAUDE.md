# Devmenu

Windows-only popup/terminal menu to start, stop and open local dev environments (Windows and WSL), plus an EC2 -> SSH config sync. Distributed as a portable `devmenu.exe`.

## Stack

- Language / runtime: PowerShell 7 (scripts), C# 5 (launcher, compiled with the .NET Framework `csc.exe` that ships with Windows)
- Framework: WinForms, custom-painted controls
- Key libraries: vendored, no package manager at build time: WebView2 SDK 1.0.4370.26 (`src/lib/webview2/`), Toast UI Editor 3.2.3 + Prism 1.30.0 bundled into `src/notes/notes-lib.js`/`.css` by `tools/notes-bundle/build.ps1` (Node, only to update the bundle); KM huisstijl theme files in `src/km/` (copied unchanged from the km-huisstijl repo)
- Package manager: none

## Commands

| Task       | Command                         |
|------------|---------------------------------|
| Run        | `pwsh ./src/devmenu.ps1 gui` (or no argument for the terminal menu) |
| Status     | `pwsh ./src/devmenu.ps1 status` |
| Build      | `./build.ps1 [-Version 1.00.00]` -> `dist/devmenu.exe` (also parses every script) |
| Test       | <no test suite yet; build.ps1 does a syntax check> |

## Structure

- `src/` — the scripts embedded in the exe: `devmenu.ps1` (entry, terminal menu), `devlib.ps1` (config, process/status logic), `devgui.ps1` (popup, theme picker, Km* UI helpers), `deveditor.ps1` (project + group editor, copy/paste), `devtray.ps1` (tray icon, notifications), `devdocker.ps1` (docker overview), `devssh.ps1` (SSH servers: config parsing, Windows/WSL file access, connect, the SSH dialog; no devlib dependency), `devsites.ps1` (website poller: `sites.psd1`, parallel GET checks, the offline/online state machine, the Websites dialog), `devphp.ps1` (PHP patches: read-only probe over ssh, patch and unattended-upgrades setup scripts (bash, sent base64 or via stdin), Discord notices, the PHP-patches dialog opened from the SSH dialog; webhook in `php.psd1`), `devnotes.ps1` (notes: `.md` storage under `notes\`, the WebView2 window and its request handler, Ctrl+Alt+N hotkey)
- `src/notes/` — the notes page (`index.html`, `notes.js`, `notes.css`) plus the vendored editor bundle; served from the app folder as `https://devmenu.notes/`, the notes folder as `https://notes.data/`
- `src/samples/` — first-run configs copied to `%LOCALAPPDATA%\devmenu\`
- `src/ssh-sync/` — `Sync-SshHosts.ps1` (read-only `aws ec2 describe-instances` -> `~/.ssh/config.d/aws.conf` on Windows or in WSL, `-Target win|wsl`; dot-sources `devssh.ps1`)
- `launcher/` — `DevmenuLauncher.cs`: extracts the embedded scripts per build to `%LOCALAPPDATA%\devmenu\app\<version>-<hash>\` and runs pwsh
- `.github/workflows/release.yml` — builds and attaches the exe on a published release

## Conventions

- User data never lives next to the code: `%LOCALAPPDATA%\devmenu` (override with `DEVMENU_HOME` for tests).
- UI text in Dutch, code and comments in English.
- Colours only from the theme tokens (`$script:Pal[...]`); status is never colour-only.
- Version format `1.00.00`, no `v` prefix.

## Pitfalls

- PowerShell variables are case-insensitive: `$p`/`$P`, `$t`/`$T`, `$z`/`$Z` clash (palette is `$script:Pal`).
- `[Math]::Min(1, $double)` picks the int overload; use `1.0`.
- A statement line inside `@( ... )` that outputs a 2-element array is unrolled; prefix it with `,`.
- Test the GUI with in-process `DrawToBitmap` captures, never with synthetic mouse clicks.
- The popup runs in `Application.Run` and only hides on Esc/X; event handlers (also the tray menu, via `$script:Gui`) reach `Show-DevGuiOnce` locals through PowerShell's dynamic scope.
- A function returning a one-element array unrolls it to the element (a hashtable then has `.Count` = number of keys): wrap calls like `@(Get-DevGroups)`.
- The launcher must compile with C# 5 (no string interpolation, no `?.`).
- Per-monitor DPI: sizes use `$script:Zoom` (text size x monitor DPI). Fonts are in pixels; a control's `Font` uses `Get-KmFont -Control`, because WinForms scales control fonts by the DPI itself.
- Use `KmLabel` (GDI+ ClearType) instead of `Windows.Forms.Label`: plain GDI labels render Inter without anti-aliasing at 100% scaling.
- The updater reads `releases/latest` of the public repo (`DEVMENU_UPDATE_URL` overrides it for tests); the release asset must be named `devmenu.exe` and its ProductVersion must equal the tag.
- WSL files go through `wsl.exe -e sh -c` (stdin/stdout), never `\\wsl$`: permissions stay 600. pwsh pipes stdin with CRLF and expands a leading `~` in native arguments to the Windows home.
- Windows Terminal treats `;` in a command line as a new command: never put one in a `wt.exe` command.
- Notes window: WebView2 events fire on the UI thread; handlers may only use script scope (the window outlives popup rebuilds). Page <-> host requests carry `rid`, never `id` (that is the note id). `ConvertTo-Json` unrolls one-element arrays: the page normalises with `arr()`.
- Note ids are built from folder/file names, never cut from a full path (the notes folder can be an 8.3 short path). Use `[IO.File]::Move` instead of `Move-Item` for paths that may contain `~` or `[`.
- `DEVMENU_DEVTOOLS=1` enables DevTools and browser keys in the notes window.
- PHP patches: ssh runs with `BatchMode=yes` (no prompts in the background); hosts that need a sudo password get a console window (`UseShellExecute`, so `ExitCode` is the remote exit code; 3 = nothing to do). Build ssh arguments with `ProcessStartInfo.ArgumentList`, never a joined string.
- `DEVMENU_SSH_DIR` points the ssh folder to a test copy (a Windows path, or a Linux path for WSL).

## Out of scope / don't

- Stop commands must never delete data (`down -v`, `ddev delete`, DB resets); the editor enforces this.
- Docker cleanup removes stopped containers only, never volumes or images.
- AWS access stays read-only.
- Server changes only through `devphp.ps1`, and only after a confirm dialog: upgrading the installed `phpX.Y` packages (never another PHP series) and the unattended-upgrades setup. Forge servers are skipped. The Discord webhook never goes in the repo or on a command line.
- The website poller only sends plain GETs (no credentials, no cookies); certificate errors count as offline.
- The notes page never loads anything from the internet (CSP `default-src 'self'`); links open in the default browser.
- Never commit personal configs, IPs, account ids or key names.
