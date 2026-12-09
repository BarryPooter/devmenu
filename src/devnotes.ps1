# Notes: markdown files under <StateDir>\notes (general) and notes\<projectkey>\ (per project), with pasted
# images in an img\ folder next to the note. Edited in a WebView2 window that shows src\notes\index.html
# (Toast UI editor, vendored in src\notes; WebView2 SDK in src\lib\webview2). Dot-sourced by devmenu.ps1.
# The window outlives popup rebuilds: its state lives in $script:Notes and its handlers only use script scope.
# The page never loads anything from the internet; it asks this file for every read and write.

# ======================= storage =======================

function Get-DevNotesDir {
    $d = Join-Path $script:StateDir 'notes'
    if (-not (Test-Path $d)) { New-Item -ItemType Directory $d -Force | Out-Null }
    $d
}

# Project keys become folder names: no path tricks, and img is reserved for the general notes' images.
function Test-DevNoteScope([string]$Scope) { -not $Scope -or ($Scope -match '^[\w.-]+$' -and $Scope -ne 'img' -and $Scope -notmatch '^\.+$') }

# Id = path relative to the notes folder with forward slashes ("todo.md", "kmservice/deploy.md").
function Resolve-DevNotePath([string]$Id) {
    if ($Id -notmatch '^(?:([\w.-]+)/)?([^/\\:*?"<>|]+\.md)$' -or -not (Test-DevNoteScope $Matches[1])) { throw "Ongeldige notitie: $Id" }
    Join-Path (Get-DevNotesDir) ($Id -replace '/', '\')
}

function Get-DevNoteTitle([string]$Md) {
    $line = [regex]::Match($Md, '(?m)^[ \t]*(\S.*?)\s*$').Groups[1].Value   # first non-blank line
    $t = $line -replace '^\s*(#{1,6}\s+|[-*+]\s+(\[[ xX]\]\s+)?|\d+\.\s+|>\s*)', '' -replace '[*_`~]|\[([^\]]*)\]\([^)]*\)', '$1'
    $t = $t.Trim()
    if ($t) { $t } else { 'Naamloos' }
}

function Get-DevNoteSlug([string]$Title) {
    $s = $Title.Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}', ''
    $s = ($s.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    if ($s.Length -gt 60) { $s = $s.Substring(0, 60).TrimEnd('-') }
    if ($s) { $s } else { 'notitie' }
}

# A free file name in $Dir: slug.md, slug-2.md, ... ($Keep is the note's own current file, which counts as free).
function Get-DevNoteFreeName([string]$Dir, [string]$Slug, [string]$Keep) {
    for ($n = 1; ; $n++) {
        $name = if ($n -eq 1) { "$Slug.md" } else { "$Slug-$n.md" }
        $full = Join-Path $Dir $name
        if (-not (Test-Path -LiteralPath $full) -or $full -eq $Keep) { return $name }
    }
}

function Join-DevNoteId([string]$Scope, [string]$Name) { if ($Scope) { "$Scope/$Name" } else { $Name } }
function Get-DevNoteScope([string]$Id) { if ($Id.Contains('/')) { $Id.Split('/')[0] } else { '' } }

# The folder of a scope ('' = general), created when needed.
function Get-DevNoteDir([string]$Scope) {
    if (-not (Test-DevNoteScope $Scope)) { throw "Ongeldig project: $Scope" }
    $dir = Get-DevNotesDir
    if ($Scope) { $dir = Join-Path $dir $Scope; New-Item -ItemType Directory $dir -Force | Out-Null }
    $dir
}

function Get-DevNoteMtime([string]$Path) { [DateTimeOffset]::new([IO.File]::GetLastWriteTimeUtc($Path)).ToUnixTimeMilliseconds() }

# Ids are built from known names, never cut from a path (the notes folder may be spelled as an 8.3 short path).
function Get-DevNoteInfo([string]$Id, [string]$Md, [switch]$NoText) {
    $path = Resolve-DevNotePath $Id
    if (-not $PSBoundParameters.ContainsKey('Md')) { $Md = [IO.File]::ReadAllText($path) }
    $info = @{ id = $Id; scope = (Get-DevNoteScope $Id); title = (Get-DevNoteTitle $Md); mtime = (Get-DevNoteMtime $path) }
    if (-not $NoText) { $info.text = $Md }
    $info
}

# All notes, newest first. The text is included: the page searches in it. Unchanged files come from a cache.
$script:NoteCache = @{}
function Get-DevNotes {
    $root = Get-DevNotesDir
    $files = @(Get-ChildItem -LiteralPath $root -Filter *.md -File | ForEach-Object { @{ Id = $_.Name; At = $_.LastWriteTimeUtc } }) +
             @(Get-ChildItem -LiteralPath $root -Directory | Where-Object { Test-DevNoteScope $_.Name } | ForEach-Object {
                 $scope = $_.Name; Get-ChildItem -LiteralPath $_.FullName -Filter *.md -File | ForEach-Object { @{ Id = "$scope/$($_.Name)"; At = $_.LastWriteTimeUtc } } })
    $cache = @{}
    foreach ($f in $files) {
        $c = $script:NoteCache[$f.Id]
        $cache[$f.Id] = if ($c -and $c.At -eq $f.At) { $c } else { @{ At = $f.At; Info = (Get-DevNoteInfo $f.Id) } }
    }
    $script:NoteCache = $cache
    @($files | Sort-Object { $_.At } -Descending | ForEach-Object { $cache[$_.Id].Info })
}

# Number of notes per project key.
function Get-DevNoteCounts {
    $counts = @{}
    foreach ($d in Get-ChildItem -LiteralPath (Get-DevNotesDir) -Directory) {
        $n = @(Get-ChildItem -LiteralPath $d.FullName -Filter *.md -File).Count
        if ($n -and (Test-DevNoteScope $d.Name)) { $counts[$d.Name] = $n }
    }
    $counts
}

function Write-DevNoteFile([string]$Path, [string]$Md) {
    $tmp = "$Path.tmp-$PID"
    [IO.File]::WriteAllText($tmp, $Md, [Text.UTF8Encoding]::new($false))
    [IO.File]::Move($tmp, $Path, $true)
}

function New-DevNote([string]$Scope, [string]$Md = '') {
    $dir = Get-DevNoteDir $Scope
    $name = Get-DevNoteFreeName $dir (Get-DevNoteSlug (Get-DevNoteTitle $Md))
    Write-DevNoteFile (Join-Path $dir $name) $Md
    Get-DevNoteInfo (Join-DevNoteId $Scope $name) $Md
}

function Get-DevNote([string]$Id) {
    $path = Resolve-DevNotePath $Id
    if (-not (Test-Path -LiteralPath $path)) { throw 'Deze notitie bestaat niet meer.' }
    Get-DevNoteInfo $Id
}

# Saves unless the file changed on disk since $KnownMtime (edited elsewhere): then status 'conflict', unless -Force.
# The file follows the title: a new first line renames it when that name is free.
# The answer has no text: the page already has it.
function Save-DevNote([string]$Id, [string]$Md, [long]$KnownMtime, [switch]$Force) {
    $path = Resolve-DevNotePath $Id
    $exists = Test-Path -LiteralPath $path
    if ($exists -and -not $Force -and (Get-DevNoteMtime $path) -ne $KnownMtime) { return @{ status = 'conflict' } }
    Write-DevNoteFile $path $Md
    $dir = Split-Path $path; $title = Get-DevNoteTitle $Md; $slug = Get-DevNoteSlug $title
    $base = [IO.Path]::GetFileNameWithoutExtension($path)
    if ($base -ne $slug -and $base -notmatch "^$([regex]::Escape($slug))-\d+$") {
        $target = Join-Path $dir (Get-DevNoteFreeName $dir $slug $path)
        if ($target -ne $path) { [IO.File]::Move($path, $target); $path = $target; $Id = Join-DevNoteId (Get-DevNoteScope $Id) (Split-Path $target -Leaf) }
    }
    @{ status = 'ok'; id = $Id; scope = (Get-DevNoteScope $Id); title = $title; mtime = (Get-DevNoteMtime $path) }
}

# Moves a note (and the images it links to) to another project folder, or to the general notes ('').
function Move-DevNote([string]$Id, [string]$Scope) {
    $path = Resolve-DevNotePath $Id
    $dir = Get-DevNoteDir $Scope
    if ($Scope -eq (Get-DevNoteScope $Id)) { return Get-DevNoteInfo $Id }
    $md = [IO.File]::ReadAllText($path)
    foreach ($m in [regex]::Matches($md, '\]\(img/([\w.-]+)\)')) {
        $img = Join-Path (Split-Path $path) "img\$($m.Groups[1].Value)"
        if (Test-Path -LiteralPath $img) {
            New-Item -ItemType Directory (Join-Path $dir 'img') -Force | Out-Null
            Copy-Item -LiteralPath $img -Destination (Join-Path $dir 'img') -Force   # copy: another note may use it too
        }
    }
    $name = Get-DevNoteFreeName $dir ([IO.Path]::GetFileNameWithoutExtension($path))
    [IO.File]::Move($path, (Join-Path $dir $name))
    Get-DevNoteInfo (Join-DevNoteId $Scope $name) $md
}

# To the Recycle Bin. An empty note (never typed in) is simply removed: the page drops it when you leave it,
# and a note made with Ctrl+Alt+N can be left empty.
function Remove-DevNote([string]$Id) {
    $path = Resolve-DevNotePath $Id
    if (-not (Test-Path -LiteralPath $path)) { return }
    if (-not ([IO.File]::ReadAllText($path).Trim())) { [IO.File]::Delete($path); return }
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, 'OnlyErrorDialogs', 'SendToRecycleBin')
}

# Saves a pasted image next to the note; returns the relative link for the markdown (img/<name>).
function Save-DevNoteImage([string]$Id, [byte[]]$Bytes, [string]$Ext) {
    if ($Ext -notin 'png', 'jpg', 'jpeg', 'gif', 'webp') { throw "Dit soort plaatje kan niet: $Ext" }
    $dir = Join-Path (Split-Path (Resolve-DevNotePath $Id)) 'img'
    New-Item -ItemType Directory $dir -Force | Out-Null
    $name = '{0:yyyyMMdd-HHmmss}-{1}.{2}' -f (Get-Date), ([guid]::NewGuid().ToString('N').Substring(0, 6)), $Ext
    [IO.File]::WriteAllBytes((Join-Path $dir $name), $Bytes)
    "img/$name"
}

# CF_HTML needs a header with byte offsets; plain text goes along for editors that do not take HTML.
function Set-DevClipboardHtml([string]$Html, [string]$Text) {
    $pre = '<html><body><!--StartFragment-->'; $post = '<!--EndFragment--></body></html>'
    $hdr = "Version:0.9`r`nStartHTML:{0:D10}`r`nEndHTML:{1:D10}`r`nStartFragment:{2:D10}`r`nEndFragment:{3:D10}`r`n"
    $len = { param($s) [Text.Encoding]::UTF8.GetByteCount($s) }
    $h0 = & $len ($hdr -f 0, 0, 0, 0)
    $sf = $h0 + (& $len $pre); $ef = $sf + (& $len $Html)
    $cf = ($hdr -f $h0, ($ef + (& $len $post)), $sf, $ef) + $pre + $Html + $post
    $data = [Windows.Forms.DataObject]::new()
    if ($Html) { $data.SetText($cf, 'Html') }
    $data.SetText($Text, 'UnicodeText')
    [Windows.Forms.Clipboard]::SetDataObject($data, $true)
}

# ======================= window =======================

function Test-DevWebView2 {
    if ($script:WebView2Ok) { return $true }
    try {
        $lib = Join-Path $PSScriptRoot 'lib\webview2'
        if (-not ('Microsoft.Web.WebView2.WinForms.WebView2' -as [type])) {
            Add-Type -Path (Join-Path $lib 'Microsoft.Web.WebView2.Core.dll')
            Add-Type -Path (Join-Path $lib 'Microsoft.Web.WebView2.WinForms.dll')
        }
        [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($lib)
        [void][Microsoft.Web.WebView2.Core.CoreWebView2Environment]::GetAvailableBrowserVersionString()
        $script:WebView2Ok = $true
    } catch {
        $script:WebView2Ok = $false
    }
    $script:WebView2Ok
}

# Theme and text size of the popup, for the page.
function Get-DevNotesTheme {
    @{ type = 'theme'; key = $script:Cfg.Theme; dark = [bool]$script:Pal.Dark }
}

function Send-DevNotes([hashtable]$Msg) {
    $n = $script:Notes
    if (-not $n) { return }
    if (-not $n.Ready) { $n.Queue.Add($Msg); return }
    $n.View.CoreWebView2.PostWebMessageAsJson(($Msg | ConvertTo-Json -Depth 6 -Compress))
}

function Update-DevNotesTheme {
    $n = $script:Notes
    if (-not $n) { return }
    $n.View.ZoomFactor = $script:TextSizes[$script:Cfg.TextSize]
    Send-DevNotes (Get-DevNotesTheme)
}

function Get-DevNotesProjects { @(Get-DevProjects | ForEach-Object { @{ key = $_.Key; label = $_.Label } }) }

function Invoke-DevNotesChanged { if ($script:Gui -and $script:Gui.NotesChanged) { & $script:Gui.NotesChanged } }

# One request from the page; the return value is sent back as the answer.
function Invoke-DevNotesRequest([hashtable]$M) {
    switch ($M.type) {
        'ready' {
            $script:Notes.Ready = $true
            @{ projects = (Get-DevNotesProjects); notes = (Get-DevNotes); theme = (Get-DevNotesTheme)
               code = [bool](Get-DevEditors).Code }
        }
        'list'   { Get-DevNotes }
        'open'   { Get-DevNote $M.id }
        'stat'   { $p = Resolve-DevNotePath $M.id; if (Test-Path -LiteralPath $p) { @{ exists = $true; mtime = (Get-DevNoteMtime $p) } } else { @{ exists = $false } } }
        'save'   { Save-DevNote $M.id $M.md ([long]$M.mtime) -Force:([bool]$M.force) }
        'create' { $r = New-DevNote $M.scope "$($M.md)"; Invoke-DevNotesChanged; $r }
        'move'   { $r = Move-DevNote $M.id $M.scope; Invoke-DevNotesChanged; $r }
        'delete' { Remove-DevNote $M.id; Invoke-DevNotesChanged; $true }
        'image'  { Save-DevNoteImage $M.id ([Convert]::FromBase64String($M.data)) "$($M.ext)".ToLowerInvariant() }
        'clip'   { Set-DevClipboardHtml $M.html $M.text; $true }
        'reveal' { Start-Process explorer.exe "/select,`"$(Resolve-DevNotePath $M.id)`"" | Out-Null; $true }
        'vscode' { $c = (Get-DevEditors).Code; if ($c) { Start-Process $c -ArgumentList "`"$(Resolve-DevNotePath $M.id)`"" -WindowStyle Hidden | Out-Null }; [bool]$c }
        'url'    { if ("$($M.url)" -match '^(https?|mailto):') { Open-DevUrl $M.url }; $true }
        'hide'   { $script:Notes.Form.Hide(); $true }
        'flushed' { $script:Notes.Flushed = $true; $true }
        default  { throw "Onbekend verzoek: $($M.type)" }
    }
}

function New-DevNotesWindow {
    $dpi = if ($script:Dpi) { $script:Dpi } else { 1.0 }
    $boundsFile = Join-Path $script:StateDir 'notes-window.json'
    $b = if (Test-Path $boundsFile) { try { Get-Content $boundsFile -Raw | ConvertFrom-Json } catch { $null } }
    # Not "Devmenu": the launcher finds the popup by that exact title.
    $form = [Windows.Forms.Form]@{ Text = 'Devmenu - Notities'; Width = [int](1180 * $dpi); Height = [int](760 * $dpi); StartPosition = 'CenterScreen'
                                   MinimumSize = [Drawing.Size]::new([int](720 * $dpi), [int](420 * $dpi)); ShowInTaskbar = $true }
    if ($b -and [Windows.Forms.Screen]::AllScreens.WorkingArea.IntersectsWith([Drawing.Rectangle]::new($b.X, $b.Y, $b.W, $b.H)) -contains $true) {
        $form.StartPosition = 'Manual'; $form.Bounds = [Drawing.Rectangle]::new($b.X, $b.Y, $b.W, $b.H)
        if ($b.Max) { $form.WindowState = 'Maximized' }
    }
    if ($script:Tray) { $form.Icon = $script:Tray.Icon }
    if ($script:Pal -and $script:Pal['bg']) { $form.BackColor = $script:Pal['bg'] }   # no white flash while the page loads
    $view = [Microsoft.Web.WebView2.WinForms.WebView2]@{ Dock = 'Fill' }
    $view.CreationProperties = [Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties]@{ UserDataFolder = (Join-Path $script:StateDir 'webview2') }
    if ($script:Pal -and $script:Pal['bg']) { $view.DefaultBackgroundColor = $script:Pal['bg'] }
    $form.Controls.Add($view)
    $script:Notes = @{ Form = $form; View = $view; Ready = $false; Flushed = $false; Queue = [Collections.Generic.List[hashtable]]::new(); BoundsFile = $boundsFile; Error = $null }

    $view.add_CoreWebView2InitializationCompleted({
        param($s, $e)
        $n = $script:Notes
        if (-not $e.IsSuccess) { $n.Error = "$($e.InitializationException.Message)"; Show-DevNotice 'notes' 'Notities' "WebView2 start niet: $($n.Error)"; return }
        $core = $n.View.CoreWebView2
        $core.Settings.AreDevToolsEnabled = [bool]$env:DEVMENU_DEVTOOLS
        $core.Settings.IsStatusBarEnabled = $false
        $core.Settings.AreBrowserAcceleratorKeysEnabled = [bool]$env:DEVMENU_DEVTOOLS
        $core.Settings.IsZoomControlEnabled = $false
        $core.SetVirtualHostNameToFolderMapping('devmenu.notes', $PSScriptRoot, 'Allow')
        $core.SetVirtualHostNameToFolderMapping('notes.data', (Get-DevNotesDir), 'DenyCors')
        # Only the notes page itself; a link opens in the default browser.
        $core.add_NavigationStarting({
            param($s2, $a)
            if ($a.Uri -like 'https://devmenu.notes/*') { return }
            $a.Cancel = $true
            if ($a.Uri -match '^(https?|mailto):') { Open-DevUrl $a.Uri }
        })
        $core.add_NewWindowRequested({ param($s2, $a) $a.Handled = $true; if ($a.Uri -match '^(https?|mailto):') { Open-DevUrl $a.Uri } })
        $core.add_WebMessageReceived({
            param($s2, $a)
            $m = $null
            try {
                $m = $a.WebMessageAsJson | ConvertFrom-Json -AsHashtable
                $data = Invoke-DevNotesRequest $m
                $reply = @{ re = $m.rid; ok = $true; data = $data }
            } catch {
                $reply = @{ re = $(if ($m) { $m.rid }); ok = $false; error = "$($_.Exception.Message)" }
            }
            if ($reply.re) { $script:Notes.View.CoreWebView2.PostWebMessageAsJson(($reply | ConvertTo-Json -Depth 6 -Compress)) }
            if ($m -and $m.type -eq 'ready') {
                Update-DevNotesTheme
                foreach ($q in @($script:Notes.Queue)) { Send-DevNotes $q }
                $script:Notes.Queue.Clear()
            }
        })
        $core.Navigate('https://devmenu.notes/notes/index.html')
    })
    $form.add_Activated({ Send-DevNotes @{ type = 'focus' } })
    # Hidden for 10 minutes: free the WebView2 processes; the next open starts it again.
    $idle = [Windows.Forms.Timer]@{ Interval = 600000 }
    $idle.add_Tick({ $script:Notes.Idle.Stop(); if (-not $script:Notes.Form.Visible) { Close-DevNotes } })
    $script:Notes.Idle = $idle
    $form.add_VisibleChanged({ if (-not $script:Notes -or $script:Notes.Closing) { return }; $i = $script:Notes.Idle; if ($script:Notes.Form.Visible) { $i.Stop() } else { $i.Start() } })
    $form.add_FormClosing({
        # X or Alt+F4 hides (the window opens instantly next time); quitting devmenu disposes it.
        $n = $script:Notes
        $r = $n.Form.RestoreBounds
        @{ X = $r.X; Y = $r.Y; W = $r.Width; H = $r.Height; Max = ($n.Form.WindowState -eq 'Maximized') } | ConvertTo-Json -Compress | Set-Content $n.BoundsFile -Encoding utf8
        if ($_.CloseReason -eq 'UserClosing' -and -not $n.Closing) { $_.Cancel = $true; Send-DevNotes @{ type = 'flush' }; $n.Form.Hide() }
    })
    [void]$view.EnsureCoreWebView2Async()
}

# Opens the notes window: on a project's notes ($Scope), or with a new note (-New, in $Scope or general).
function Show-DevNotes([string]$Scope, [switch]$New) {
    if (-not (Test-DevWebView2)) {
        $r = [Windows.Forms.MessageBox]::Show("Voor notities is de Microsoft Edge WebView2 Runtime nodig. Die zit standaard in Windows 11, maar is hier niet gevonden.`n`nDownloadpagina openen?",
                                              'Notities', 'YesNo', 'Warning')
        if ($r -eq 'Yes') { Open-DevUrl 'https://developer.microsoft.com/microsoft-edge/webview2/' }
        return
    }
    if (-not $script:Notes -or $script:Notes.Form.IsDisposed) { New-DevNotesWindow }
    $n = $script:Notes
    Send-DevNotes @{ type = 'show'; scope = "$Scope"; new = [bool]$New; projects = (Get-DevNotesProjects) }
    if (-not $n.Form.Visible) { $n.Form.Show() }
    if ($n.Form.WindowState -eq 'Minimized') { $n.Form.WindowState = 'Normal' }
    $n.Form.Activate()
    [void]$n.View.Focus()
}

# On quit: let the page save its last change (at most a second), then dispose the window.
function Close-DevNotes {
    $n = $script:Notes
    if (-not $n) { return }
    if ($n.Ready -and -not $n.Form.IsDisposed) {
        $n.Flushed = $false; Send-DevNotes @{ type = 'flush' }
        $until = (Get-Date).AddSeconds(1)
        while (-not $n.Flushed -and (Get-Date) -lt $until) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 15 }
    }
    $n.Closing = $true
    if ($n.Idle) { $n.Idle.Dispose() }
    if (-not $n.Form.IsDisposed) { $n.Form.Close(); $n.Form.Dispose() }
    $script:Notes = $null
}

# ======================= global hotkey =======================

# Ctrl+Alt+N opens a new general note from anywhere. RegisterHotKey needs a window handle with a message loop;
# a NativeWindow subclass (WndProc cannot be overridden from PowerShell) raises an event on WM_HOTKEY.
function Register-DevNotesHotkey {
    if ($null -ne $script:NotesHotkey) { return }   # registered, or already found taken ($false)
    if (-not ('DevHotkey' -as [type])) {
        $refs = @([Windows.Forms.NativeWindow], [ComponentModel.Component]) | ForEach-Object { $_.Assembly.Location }
        $refs += [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -in 'System.Windows.Forms.Primitives', 'System.ComponentModel.Primitives', 'System.Runtime', 'System.Runtime.InteropServices', 'netstandard' } | ForEach-Object Location
        Add-Type -ReferencedAssemblies ($refs | Select-Object -Unique) -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class DevHotkey : System.Windows.Forms.NativeWindow, IDisposable {
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr h, int id, uint mod, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr h, int id);
    public event EventHandler Pressed;
    public bool Registered { get; private set; }
    public DevHotkey(uint mod, uint vk) {
        CreateHandle(new System.Windows.Forms.CreateParams());
        Registered = RegisterHotKey(Handle, 1, mod | 0x4000, vk);   // 0x4000 = MOD_NOREPEAT
    }
    protected override void WndProc(ref System.Windows.Forms.Message m) {
        if (m.Msg == 0x0312 && Pressed != null) Pressed(this, EventArgs.Empty);   // WM_HOTKEY
        base.WndProc(ref m);
    }
    public void Dispose() { if (Registered) UnregisterHotKey(Handle, 1); DestroyHandle(); }
}
'@
    }
    $hk = [DevHotkey]::new(3, 0x4E)   # MOD_ALT | MOD_CONTROL, N
    if (-not $hk.Registered) {
        $hk.Dispose()
        Show-DevNotice 'notes-hotkey' 'Notities' 'Ctrl+Alt+N is al in gebruik door een ander programma. Open notities via de popup of het systeemvak.' 'Info'
        $script:NotesHotkey = $false
        return
    }
    $hk.add_Pressed({ Show-DevNotes -New })
    $script:NotesHotkey = $hk
}

function Unregister-DevNotesHotkey {
    if ($script:NotesHotkey) { $script:NotesHotkey.Dispose() }
    $script:NotesHotkey = $null
}
