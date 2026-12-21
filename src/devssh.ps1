# SSH servers: read the ssh config (Windows or WSL), group the hosts per environment, connect in a terminal,
# and the SSH dialog. The logic part needs neither devlib.ps1 nor the GUI: Sync-SshHosts.ps1 dot-sources it too.
# Where ssh runs (win | wsl) is a user setting (SshHost in window.json); default Windows.
# DEVMENU_SSH_DIR points the ssh folder elsewhere for tests (a Windows path, or a Linux path for WSL).

# Environments in display order: label, chip text and the theme tokens of their colour.
$script:SshEnvs = [ordered]@{
    prd   = @{ Label = 'Productie';            Chip = 'PRODUCTIE'; Tok = 'danger' }
    acc   = @{ Label = 'Staging / acceptatie'; Chip = 'STAGING';   Tok = 'warning' }
    dev   = @{ Label = 'Test / development';   Chip = 'TEST';      Tok = 'info' }
    other = @{ Label = 'Overig';               Chip = 'OVERIG';    Tok = 'text-muted' }
}

# Environment from a host name or Name tag, on whole words: "veldkamp-prd-01" -> prd, "jenkins-staging-x" -> acc.
function Get-DevSshEnv([string]$Name) {
    $words = @($Name.ToLower() -split '[^a-z0-9]+' | Where-Object { $_ })
    if ($words -match '^(prd|prod|production|productie|live)\d*$') { return 'prd' }
    if ($words -match '^(staging|stage|stg|acc|acceptatie|acceptance)\d*$') { return 'acc' }
    if ($words -match '^(dev|develop|development|test|tst|testing|local)\d*$') { return 'dev' }
    'other'
}

# Setting from window.json; win when missing.
function Get-DevSshTarget([string]$StateDir) {
    $f = Join-Path $StateDir 'window.json'
    $v = if (Test-Path $f) { try { (Get-Content $f -Raw | ConvertFrom-Json).SshHost } catch { $null } }
    if ($v -eq 'wsl') { 'wsl' } else { 'win' }
}

# "Windows" or "WSL (distro)", for status and log lines.
function Get-DevSshWhere([string]$Target, [string]$Distro) {
    if ($Target -eq 'wsl') { "WSL$(if ($Distro) { " ($Distro)" })" } else { 'Windows' }
}

function Get-DevSshDir([string]$Target) {
    if ($env:DEVMENU_SSH_DIR) { return $env:DEVMENU_SSH_DIR }
    if ($Target -eq 'wsl') { '' } else { Join-Path $HOME '.ssh' }   # '' = $HOME/.ssh inside WSL
}

# wsl.exe arguments up to and including the command: -d <distro> only when one is configured.
function Get-DevWslArgs([string]$Distro) { if ($Distro) { @('-d', $Distro) } else { @() } }

# Runs a sh script in WSL with arguments; stdin from $InputText when given (pwsh ends it with CRLF). Output as UTF-8 lines.
function Invoke-DevWslSh([string]$Distro, [string]$Script, [string[]]$ShArgs = @(), [string]$InputText) {
    $enc = [Console]::OutputEncoding
    try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch { }
    try {
        $wa = @(Get-DevWslArgs $Distro) + @('-e', 'sh', '-c', $Script, 'sh') + $ShArgs
        if ($PSBoundParameters.ContainsKey('InputText')) { $InputText | & wsl.exe @wa 2>&1 } else { & wsl.exe @wa 2>&1 }
    } finally { try { [Console]::OutputEncoding = $enc } catch { } }
}

# The main config plus config.d/*.conf as @{ Name; Text } (Name relative to the ssh folder). Missing files are skipped.
function Read-DevSshFiles([string]$Target, [string]$Distro) {
    $dir = Get-DevSshDir $Target
    if ($Target -eq 'wsl') {
        $sh = 'd=${1:-$HOME/.ssh}; cd "$d" 2>/dev/null || exit 0
for f in config config.d/*.conf; do [ -f "$f" ] || continue; printf "\n@@devmenu-file %s\n" "$f"; cat "$f"; done'
        $out = Invoke-DevWslSh $Distro $sh @($dir)
        if ($LASTEXITCODE) { throw "WSL niet bereikbaar: $(($out | Select-Object -First 2) -join ' ')" }
        $name = $null; $lines = [Collections.Generic.List[string]]::new()
        foreach ($line in @($out) + '@@devmenu-file ') {
            if ("$line" -match '^@@devmenu-file (.*)$') {
                if ($name) { @{ Name = $name; Text = ($lines -join "`n") } }
                $name = $Matches[1]; $lines.Clear()
            } elseif ($name) { $lines.Add("$line") }
        }
        return
    }
    if (-not (Test-Path -LiteralPath $dir)) { return }
    $paths = @(Get-Item -LiteralPath (Join-Path $dir 'config') -ErrorAction SilentlyContinue) + @(Get-ChildItem (Join-Path $dir 'config.d') -Filter *.conf -File -ErrorAction SilentlyContinue | Sort-Object Name)
    foreach ($p in $paths | Where-Object { $_ }) {
        @{ Name = $p.FullName.Substring($dir.TrimEnd('\', '/').Length + 1).Replace('\', '/'); Text = [IO.File]::ReadAllText($p.FullName) }
    }
}

# Atomic write of one file in the ssh folder (also creates config.d). WSL: umask 077, so ssh accepts the permissions.
function Write-DevSshFile([string]$Target, [string]$Distro, [string]$Name, [string]$Text) {
    $dir = Get-DevSshDir $Target
    if ($Target -eq 'wsl') {
        $sh = 'd=${1:-$HOME/.ssh}; umask 077; mkdir -p "$d/config.d" && tr -d "\r" > "$d/$2.devmenu-tmp" && mv -f "$d/$2.devmenu-tmp" "$d/$2"'
        $out = Invoke-DevWslSh $Distro $sh @($dir, $Name) ($Text -replace "`r`n", "`n").TrimEnd("`n")
        if ($LASTEXITCODE) { throw "Schrijven in WSL mislukt: $($out -join ' ')" }
        return
    }
    $path = Join-Path $dir ($Name -replace '/', '\')
    $parent = Split-Path $path
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    [IO.File]::WriteAllText("$path.devmenu-tmp", $Text)
    Move-Item -Force "$path.devmenu-tmp" $path
}

# The subset of key files (as written in ssh-sync.psd1, ~ allowed) that exist where ssh runs.
function Test-DevSshKeys([string]$Target, [string]$Distro, [string[]]$Paths) {
    $Paths = @($Paths | Where-Object { $_ } | Select-Object -Unique)
    if (-not $Paths.Count) { return }
    if ($Target -eq 'wsl') {
        # Paths go over stdin: pwsh expands a leading ~ in native arguments to the Windows home.
        $sh = 'tr -d "\r" | while IFS= read -r f; do p=$f; case $f in "~/"*) p=$HOME/${f#??};; esac; [ -f "$p" ] && printf "%s\n" "$f"; done; exit 0'
        Invoke-DevWslSh $Distro $sh @() ($Paths -join "`n") | ForEach-Object { "$_" }
    } else {
        $Paths | Where-Object { Test-Path -LiteralPath ($_ -replace '^~', $HOME) }
    }
}

function Test-DevSshInclude([string]$ConfigText) { $ConfigText -match '(?m)^\s*Include\s+[^\r\n]*config\.d/' }

# Host blocks of one config file. A block without a concrete alias (Host *, Match) is skipped.
# The comment right above a Host line is its note; "# Tags: aws, prd, default" (written by ssh-sync) sets source, env and profile.
function ConvertFrom-DevSshConfig([string]$Text) {
    $cur = $null; $comment = [Collections.Generic.List[string]]::new()
    $generated = $Text -match '^\s*# GENERATED by ssh-sync'
    foreach ($raw in $Text -split "\r?\n") {
        $line = $raw.Trim()
        if (-not $line) { $comment.Clear(); continue }
        if ($line.StartsWith('#')) { $comment.Add($line.TrimStart('#').Trim()); continue }
        $kw, $val = $line -split '\s*=\s*|\s+', 2
        $val = "$val".Trim().Trim('"')
        switch ($kw.ToLower()) {
            'host' {
                if ($cur) { $cur }
                $aliases = @($val -split '\s+' | Where-Object { $_ -and $_ -notmatch '[*?!]' })
                $cur = $null
                if ($aliases.Count) {
                    $tags = $comment | Where-Object { $_ -match '^Tags:' } | Select-Object -First 1
                    $tagList = if ($tags) { @(($tags -replace '^Tags:\s*') -split '\s*,\s*') } else { @() }
                    $note = ($comment | Where-Object { $_ -notmatch '^Tags:' }) -join ' '
                    $envKey = if ($tagList.Count -ge 2 -and $script:SshEnvs.Contains($tagList[1])) { $tagList[1] } else { Get-DevSshEnv "$($aliases -join ' ') $note" }
                    $cur = [pscustomobject]@{ Alias = $aliases[0]; Aliases = $aliases; HostName = $null; User = $null; Port = $null; ProxyJump = $null
                                              Source = $(if ($generated -or $tagList -contains 'aws') { 'aws' } else { 'config' })
                                              Env = $envKey; Profile = $(if ($tagList.Count -ge 3) { $tagList[2] }); Note = $note }
                }
            }
            'match' { if ($cur) { $cur }; $cur = $null }
            { $_ -in 'hostname', 'user', 'port', 'proxyjump' } {
                if ($cur -and -not $cur.$kw) { $cur.$kw = $val }   # first value wins, like ssh
            }
        }
        $comment.Clear()
    }
    if ($cur) { $cur }
}

# All hosts of the config (main config first; an alias counts once) and whether config.d is included.
function Get-DevSshHostList([string]$Target, [string]$Distro) {
    $files = @(Read-DevSshFiles $Target $Distro)
    $main = $files | Where-Object { $_.Name -eq 'config' } | Select-Object -First 1
    $seen = @{}
    $hosts = foreach ($f in $files) {
        foreach ($h in ConvertFrom-DevSshConfig $f.Text) {
            if ($seen[$h.Alias]) { continue }
            $seen[$h.Alias] = $true; $h
        }
    }
    @{ Hosts = @($hosts); HasInclude = [bool]($main -and (Test-DevSshInclude $main.Text)); HasAws = [bool]($files | Where-Object { $_.Name -ne 'config' }) }
}

# Puts `Include config.d/*.conf` at the top of the main config (ssh only reads Include before the first Host
# for all hosts). Keeps the old file as config.devmenu-bak. Returns $true when it changed something.
# $Files: the result of Read-DevSshFiles when the caller already has it (saves a WSL round trip).
function Add-DevSshInclude([string]$Target, [string]$Distro, $Files) {
    if ($null -eq $Files) { $Files = Read-DevSshFiles $Target $Distro }
    $main = $Files | Where-Object { $_.Name -eq 'config' } | Select-Object -First 1
    $old = if ($main) { $main.Text } else { '' }
    if (Test-DevSshInclude $old) { return $false }
    $nl = if ($Target -eq 'wsl' -or $old -notmatch "`r`n") { "`n" } else { "`r`n" }
    if ($main) { Write-DevSshFile $Target $Distro 'config.devmenu-bak' $old }
    Write-DevSshFile $Target $Distro 'config' ("# devmenu: AWS-servers uit ssh-sync (config.d/aws.conf). Laat deze regel bovenaan staan.$nl" + "Include config.d/*.conf$nl$nl" + $old)
    $true
}

# aws.exe, also when the PATH of this process is older than the installation (Get-Command alone then fails).
function Find-DevAws {
    $c = Get-Command aws -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    $dirs = @(foreach ($scope in 'Machine', 'User') { [Environment]::GetEnvironmentVariable('Path', $scope) -split ';' }) +
            @("$env:ProgramFiles\Amazon\AWSCLIV2", "${env:ProgramFiles(x86)}\Amazon\AWSCLIV2", "$env:LOCALAPPDATA\Programs\Amazon\AWSCLIV2")
    foreach ($d in $dirs | Where-Object { $_ }) {
        $exe = Join-Path ([Environment]::ExpandEnvironmentVariables($d)) 'aws.exe'
        if (Test-Path -LiteralPath $exe) { return $exe }
    }
    $null
}

# Program and arguments that open an ssh session to $Alias in a new terminal. Windows Terminal when present
# (own tab, title and tab colour), else a console window. WSL runs ssh in the login shell (-lic), so the
# user's ssh config, agent and aliases apply.
function Get-DevSshLaunch([string]$Alias, [string]$Target, [string]$Distro, [string]$Title, [string]$TabColor, [string]$Wt) {
    if ($Alias -notmatch '^[A-Za-z0-9._@-]+$') { throw "Ongeldige hostnaam '$Alias'." }
    if ($Target -eq 'wsl') {
        $exe = 'wsl.exe'; $sshArgs = ((@(Get-DevWslArgs $Distro) + "-- exec `$SHELL -lic 'ssh $Alias'") -join ' ')
    } else {
        $exe = (Get-Command ssh.exe -ErrorAction SilentlyContinue).Source
        if (-not $exe) { $exe = Join-Path $env:WINDIR 'System32\OpenSSH\ssh.exe' }
        $sshArgs = $Alias
    }
    if (-not $Wt) { return @{ FilePath = $exe; Arguments = $sshArgs } }
    $t = ($Title -replace '[";]', '')
    $color = if ($TabColor -match '^#[0-9a-fA-F]{6}$') { " --tabColor $TabColor" } else { '' }
    $cmd = if ($Target -eq 'wsl') { "$exe $sshArgs" } else { "`"$exe`" $sshArgs" }
    @{ FilePath = $Wt; Arguments = "-w 0 new-tab --title `"$t`" --suppressApplicationTitle$color $cmd" }
}

function Start-DevSsh($SshHost, [string]$Target, [string]$Distro, [string]$TabColor) {
    $wt = (Get-Command wt.exe -ErrorAction SilentlyContinue).Source
    if (-not $wt -and (Test-Path "$env:LOCALAPPDATA\Microsoft\WindowsApps\wt.exe")) { $wt = "$env:LOCALAPPDATA\Microsoft\WindowsApps\wt.exe" }
    $l = Get-DevSshLaunch $SshHost.Alias $Target $Distro "$($script:SshEnvs[$SshHost.Env].Chip) $($SshHost.Alias)" $TabColor $wt
    Start-Process $l.FilePath -ArgumentList $l.Arguments | Out-Null
}

# Rows for the list: a header per environment (in $SshEnvs order) followed by its hosts, filtered on all words of $Query.
function Get-DevSshRows($Hosts, [string]$Query) {
    $words = @($Query.Trim() -split '\s+' | Where-Object { $_ })
    $match = @(foreach ($h in $Hosts) {
        $hay = "$($h.Aliases -join ' ') $($h.HostName) $($h.User) $($h.Note) $($h.Profile) $($script:SshEnvs[$h.Env].Label) $(if ($h.Source -eq 'aws') { 'aws' } else { 'handmatig' })"
        if (-not ($words | Where-Object { $hay.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 })) { $h }
    })
    foreach ($e in $script:SshEnvs.Keys) {
        $part = @($match | Where-Object Env -eq $e | Sort-Object Alias)
        if (-not $part.Count) { continue }
        @{ Kind = 'head'; Env = $e; Count = $part.Count }
        foreach ($h in $part) { @{ Kind = 'host'; Env = $e; Host = $h } }
    }
}

# ======================= dialog =======================
# Needs devgui.ps1 (Km* helpers, $script:Pal/Zoom) and devmenu.ps1 ($SshSync, Get-SshSyncLast).

function Show-DevSshDialog($owner, [string]$Target, [string]$Distro, [scriptblock]$OnTarget) {
    $sz = { param($n) [int]($n * $script:Zoom) }
    $st = @{ Target = $Target; Hosts = @(); Rows = @(); Sel = -1; Hover = -1; Job = $null; Handle = $null; Sync = $null
             Loading = $true; Error = $null; HasInclude = $true; HasAws = $false; Idx = @() }
    $W = & $sz 860; $H = & $sz 700; $pad = & $sz 24
    $dlg = New-KmDialog $W $H -NoEsc
    Register-KmColor $dlg 'BackColor' 'surface'

    $dlg.Controls.Add((New-KmLabel 'SSH-servers' $pad (& $sz 18) 13 'text' 'Bold'))
    $sub = New-KmLabel '' ($pad + 2) (& $sz 48) 8.5 'text-muted'; $dlg.Controls.Add($sub)
    $close = New-KmButton '' ([string][char]0xE711) 'icon' { $dlg.Close() } 'Sluiten (Esc)'
    $close.Location = [Drawing.Point]::new($W - $close.Width - (& $sz 14), (& $sz 14)); $dlg.Controls.Add($close)

    # Toolbar: search | where ssh runs | refresh from AWS.
    $barY = & $sz 84; $barH = & $sz 36
    $syncBtn = New-KmButton 'Verversen uit AWS' ([string][char]0xE72C) 'primary' { & $runSync } 'Draaiende EC2-servers ophalen (alleen lezen) en in config.d/aws.conf zetten'
    $syncBtn.Location = [Drawing.Point]::new($W - $pad - $syncBtn.Width, $barY)
    $phpBtn = New-KmButton 'PHP' ([string][char]0xE90F) 'secondary' {
        if ($st.Loading -or -not $st.Hosts.Count) { return }
        Show-DevPhpDialog $dlg $st.Hosts $st.Target $Distro
    } 'PHP-patches: alle servers scannen, patchen en automatische updates instellen'
    $phpBtn.Location = [Drawing.Point]::new($syncBtn.Left - (& $sz 12) - $phpBtn.Width, $barY)
    $segW = & $sz 176
    $seg = New-KmSegment ($phpBtn.Left - (& $sz 12) - $segW) $barY $segW $barH @(@('win', 'Windows'), @('wsl', 'WSL')) { $st.Target } {
        param($v) if ($v -eq $st.Target) { return }
        $st.Target = $v; if ($OnTarget) { & $OnTarget $v }; & $load }
    $script:Tips.SetToolTip($seg, 'Waar ssh draait: je SSH-config, sleutels en terminal van Windows of van WSL')
    $search = New-KmTextField $pad $barY ($seg.Left - (& $sz 12) - $pad) $barH
    $search.PlaceholderText = 'Zoek op naam, IP, gebruiker of omgeving'
    $dlg.Controls.AddRange(@($search.Parent, $seg, $phpBtn, $syncBtn))

    # List: one painted panel inside a scrolling panel (fast, and the keyboard selection is simple to draw).
    $listY = $barY + $barH + (& $sz 16); $footH = & $sz 52
    $outer = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new($pad - (& $sz 4), $listY); Size = [Drawing.Size]::new($W - 2 * $pad + (& $sz 8), $H - $listY - $footH); AutoScroll = $true; BackColor = [Drawing.Color]::Transparent }
    $list = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new(0, 0); Width = $outer.Width - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth; Height = $outer.Height; BackColor = [Drawing.Color]::Transparent }
    Set-DoubleBuffer $outer; Set-DoubleBuffer $list
    $outer.Controls.Add($list); $dlg.Controls.Add($outer)

    $status = New-KmLabel '' $pad ($H - $footH + (& $sz 16)) 8 'text-muted'
    $status.AutoSize = $false; $status.AutoEllipsis = $true; $status.Height = & $sz 20
    $hint = New-KmLabel "$([char]0x2191)$([char]0x2193) kiezen  $([char]0xB7)  Enter verbinden  $([char]0xB7)  Esc sluiten" 0 ($H - $footH + (& $sz 16)) 8 'text-muted'
    $script:Tips.SetToolTip($hint, 'Shift+Enter of rechtsklik: verbinden en dit venster open laten')
    $dlg.Controls.AddRange(@($status, $hint))

    $headH = & $sz 40; $rowH = & $sz 58
    $layout = {
        $y = 0
        foreach ($r in $st.Rows) { $r.Y = $y; $r.H = $(if ($r.Kind -eq 'head') { $headH } else { $rowH }); $y += $r.H }
        $list.Height = [Math]::Max($outer.Height, $y + (& $sz 8))
        $n = $st.Idx.Count
        $all = $st.Hosts.Count
        $where = Get-DevSshWhere $st.Target $Distro
        $sub.Text = if ($st.Loading) { "SSH-config lezen ($where)..." } elseif ($n -ne $all) { "$n van $all servers $([char]0xB7) ssh via $where" } else { "$all servers $([char]0xB7) ssh via $where" }
        $list.Invalidate()
    }
    $refilter = {
        $keep = if ($st.Sel -ge 0 -and $st.Sel -lt $st.Rows.Count) { $st.Rows[$st.Sel].Host.Alias }
        $st.Rows = @(Get-DevSshRows $st.Hosts $search.Text)
        # Row indexes of the hosts (headers are skipped by the keyboard and the count).
        $idx = $st.Idx = @(for ($i = 0; $i -lt $st.Rows.Count; $i++) { if ($st.Rows[$i].Kind -eq 'host') { $i } })
        $st.Sel = if ($keep -and ($found = $idx | Where-Object { $st.Rows[$_].Host.Alias -eq $keep } | Select-Object -First 1)) { $found } elseif ($idx.Count) { $idx[0] } else { -1 }
        $st.Hover = -1
        $outer.AutoScrollPosition = [Drawing.Point]::new(0, 0)
        & $layout; & $reveal
    }
    $reveal = {
        if ($st.Sel -lt 0) { return }
        $r = $st.Rows[$st.Sel]; $top = -$outer.AutoScrollPosition.Y
        # Keep the group header in view for the first host of a group.
        $y0 = if ($st.Sel -gt 0 -and $st.Rows[$st.Sel - 1].Kind -eq 'head') { $st.Rows[$st.Sel - 1].Y } else { $r.Y }
        if ($y0 -lt $top) { $outer.AutoScrollPosition = [Drawing.Point]::new(0, $y0) }
        elseif ($r.Y + $r.H -gt $top + $outer.ClientSize.Height) { $outer.AutoScrollPosition = [Drawing.Point]::new(0, $r.Y + $r.H - $outer.ClientSize.Height) }
    }
    $move = {
        param([int]$Step)
        $idx = $st.Idx; if (-not $idx.Count) { return }
        $pos = [array]::IndexOf($idx, $st.Sel)
        $pos = [Math]::Max(0, [Math]::Min($idx.Count - 1, $(if ($pos -lt 0) { 0 } else { $pos + $Step })))
        $st.Sel = $idx[$pos]; & $reveal; $list.Invalidate()
    }
    $rowAt = { param([int]$y) for ($i = 0; $i -lt $st.Rows.Count; $i++) { $r = $st.Rows[$i]; if ($y -ge $r.Y -and $y -lt $r.Y + $r.H) { return $i } }; -1 }
    $hex = { param([string]$tok) $c = $script:Pal[$tok]; if ($c) { '#{0:X2}{1:X2}{2:X2}' -f $c.R, $c.G, $c.B } }
    $connect = {
        param([switch]$KeepOpen)
        if ($st.Sel -lt 0) { return }
        $h = $st.Rows[$st.Sel].Host
        try { Start-DevSsh $h $st.Target $Distro (& $hex $script:SshEnvs[$h.Env].Tok) }
        catch { $st.Error = $_.Exception.Message; & $showStatus; return }
        if (-not $KeepOpen) { $dlg.Close() }
    }

    $list.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $z = $script:Zoom
        $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
        $w = $this.Width
        $sfC = [Drawing.StringFormat]::new(); $sfC.Alignment = 'Center'; $sfC.LineAlignment = 'Center'
        $sfL = [Drawing.StringFormat]::new(); $sfL.LineAlignment = 'Center'; $sfL.Trimming = 'EllipsisCharacter'; $sfL.FormatFlags = 'NoWrap'
        if (-not $st.Rows.Count) {
            $msg, $tip = if ($st.Loading) { 'SSH-config lezen...', '' }
                         elseif ($search.Text.Trim()) { 'Geen servers gevonden', 'Pas je zoekterm aan, of Esc om te wissen.' }
                         else { 'Nog geen servers', 'Klik op Verversen uit AWS, of zet hosts in je ~/.ssh/config.' }
            $tb = [Drawing.SolidBrush]::new($P['text']); $g.DrawString($msg, (Get-KmFont 11 'Bold'), $tb, [Drawing.RectangleF]::new(0, 60 * $z, $w, 30 * $z), $sfC); $tb.Dispose()
            $mb = [Drawing.SolidBrush]::new($P['text-muted']); $g.DrawString($tip, (Get-KmFont 8.5), $mb, [Drawing.RectangleF]::new(0, 92 * $z, $w, 24 * $z), $sfC); $mb.Dispose()
            $sfC.Dispose(); $sfL.Dispose(); return
        }
        $clip = $_.ClipRectangle
        for ($i = 0; $i -lt $st.Rows.Count; $i++) {
            $r = $st.Rows[$i]
            if ($r.Y + $r.H -lt $clip.Top -or $r.Y -gt $clip.Bottom) { continue }
            $e = $script:SshEnvs[$r.Env]; $col = $P[$e.Tok]
            if ($r.Kind -eq 'head') {
                $cy = $r.Y + $r.H / 2 + 4 * $z; $d = 8 * $z
                $b = [Drawing.SolidBrush]::new($col); $g.FillEllipse($b, 6 * $z, $cy - $d / 2, $d, $d); $b.Dispose()
                $hf = Get-KmFont 9.5 'Bold'; $label = $e.Label
                $tb = [Drawing.SolidBrush]::new($P['text']); $g.DrawString($label, $hf, $tb, [Drawing.RectangleF]::new(20 * $z, $cy - 12 * $z, $w, 24 * $z), $sfL); $tb.Dispose()
                $lw = $g.MeasureString($label, $hf).Width
                $extra = "$($r.Count)" + $(if ($r.Env -eq 'prd') { "  $([char]0xB7)  live-omgeving, let op wat je doet" })
                $mb = [Drawing.SolidBrush]::new($P[$(if ($r.Env -eq 'prd') { 'danger-ink' } else { 'text-muted' })])
                $g.DrawString($extra, (Get-KmFont 8), $mb, [Drawing.RectangleF]::new(20 * $z + $lw + 4 * $z, $cy - 12 * $z, $w, 24 * $z), $sfL); $mb.Dispose()
                continue
            }
            $h = $r.Host; $sel = $i -eq $st.Sel; $hov = $i -eq $st.Hover
            $x = 4 * $z; $y = $r.Y + 3 * $z; $rw = $w - 8 * $z; $rh = $r.H - 6 * $z; $rad = 12 * $z
            if ($sel -or $hov) { Add-KmShadow $g $x $y $rw $rh $rad 'sm' }
            $path = New-RoundPath $x $y $rw $rh $rad
            $fill = if ($sel -or $hov) { $P['hover'] } else { $P['surface'] }
            $b = [Drawing.SolidBrush]::new($fill); $g.FillPath($b, $path); $b.Dispose()
            $pen = [Drawing.Pen]::new($(if ($sel) { $P['accent'] } else { $P['border'] }), $(if ($sel) { 2 * $z } else { 1 })); $g.DrawPath($pen, $path); $pen.Dispose()
            # Environment stripe on the left (prd wider, so it stands out).
            $g.SetClip($path); $b = [Drawing.SolidBrush]::new($col); $g.FillRectangle($b, $x, $y, $(if ($r.Env -eq 'prd') { 6 } else { 4 }) * $z, $rh); $b.Dispose(); $g.ResetClip()
            $path.Dispose()

            # Right side: environment chip (text + colour, prd with a warning sign) and the connect hint.
            $cf = Get-KmFont 7 'Bold'; $chip = $e.Chip
            $icon = $r.Env -eq 'prd'
            $cw = $g.MeasureString($chip, $cf).Width + 16 * $z + $(if ($icon) { 14 * $z } else { 0 }); $ch = 20 * $z
            $cx = $x + $rw - $cw - 14 * $z; $ccy = $y + ($rh - $ch) / 2
            if ($sel -or $hov) {
                $vf = Get-KmFont 8.5 'Bold'; $vt = "Verbinden $([char]0x203A)"; $vw = $g.MeasureString($vt, $vf).Width
                $cx -= $vw + 10 * $z
                $vb = [Drawing.SolidBrush]::new($P['accent']); $g.DrawString($vt, $vf, $vb, [Drawing.RectangleF]::new($x + $rw - $vw - 12 * $z, $y, $vw + 4 * $z, $rh), $sfL); $vb.Dispose()
            }
            $soft = if ($P["$($e.Tok)-soft"]) { $P["$($e.Tok)-soft"] } else { $P['subtle'] }
            $ink = if ($P["$($e.Tok)-ink"]) { $P["$($e.Tok)-ink"] } else { $P['text-muted'] }
            $cp = New-RoundPath $cx $ccy $cw $ch ($ch / 2); $b = [Drawing.SolidBrush]::new($soft); $g.FillPath($b, $cp); $b.Dispose(); $cp.Dispose()
            $ib = [Drawing.SolidBrush]::new($ink)
            if ($icon) {
                $g.DrawString([string][char]0xE7BA, (Get-KmFont 7 -Icon), $ib, [Drawing.RectangleF]::new($cx + 6 * $z, $ccy + 1, 14 * $z, $ch), $sfC)
                $g.DrawString($chip, $cf, $ib, [Drawing.RectangleF]::new($cx + 14 * $z, $ccy + 1, $cw - 14 * $z, $ch), $sfC)
            } else { $g.DrawString($chip, $cf, $ib, [Drawing.RectangleF]::new($cx, $ccy + 1, $cw, $ch), $sfC) }
            $ib.Dispose()

            # Left: alias (+ source chip), below it user@host:port and the note.
            $tx = $x + 20 * $z; $maxW = $cx - $tx - 12 * $z
            $nf = Get-KmFont 10 'Bold'
            $tb = [Drawing.SolidBrush]::new($P['text'])
            $nw = [Math]::Min($maxW - 60 * $z, $g.MeasureString($h.Alias, $nf).Width + 2)
            $g.DrawString($h.Alias, $nf, $tb, [Drawing.RectangleF]::new($tx, $y + 6 * $z, $nw, 24 * $z), $sfL); $tb.Dispose()
            $src = if ($h.Source -eq 'aws') { 'AWS' } else { 'handmatig' }
            $sf2 = Get-KmFont 7 'Bold'; $sw = $g.MeasureString($src, $sf2).Width + 10 * $z
            $sp = New-RoundPath ($tx + $nw + 8 * $z) ($y + 10 * $z) $sw (16 * $z) (5 * $z); $b = [Drawing.SolidBrush]::new($P['subtle']); $g.FillPath($b, $sp); $b.Dispose(); $sp.Dispose()
            $mb = [Drawing.SolidBrush]::new($P['text-muted'])
            $g.DrawString($src, $sf2, $mb, [Drawing.RectangleF]::new($tx + $nw + 8 * $z, $y + 10 * $z + 1, $sw, 16 * $z), $sfC)
            $addr = "$(if ($h.User) { "$($h.User)@" })$(if ($h.HostName) { $h.HostName } else { $h.Alias })$(if ($h.Port -and $h.Port -ne '22') { ":$($h.Port)" })"
            $line2 = (@($addr, $(if ($h.ProxyJump) { "via $($h.ProxyJump)" }), $h.Note, $(if ($h.Profile -and $h.Profile -ne 'default') { "profiel $($h.Profile)" })) | Where-Object { $_ }) -join "  $([char]0xB7)  "
            $g.DrawString($line2, (Get-KmFont 8), $mb, [Drawing.RectangleF]::new($tx, $y + 29 * $z, $maxW, 20 * $z), $sfL); $mb.Dispose()
        }
        $sfC.Dispose(); $sfL.Dispose()
    })
    $list.Add_MouseMove({ $i = & $rowAt $_.Y; if ($i -ge 0 -and $st.Rows[$i].Kind -ne 'host') { $i = -1 }; if ($i -ne $st.Hover) { $st.Hover = $i; $this.Cursor = $(if ($i -ge 0) { 'Hand' } else { 'Default' }); $this.Invalidate() } })
    $list.Add_MouseLeave({ if ($st.Hover -ge 0) { $st.Hover = -1; $this.Invalidate() } })
    $list.Add_MouseDown({ $i = & $rowAt $_.Y; if ($i -ge 0 -and $st.Rows[$i].Kind -eq 'host') { $st.Sel = $i; $this.Invalidate() } })
    $list.Add_DoubleClick({ if ($st.Hover -ge 0) { & $connect } })

    # Right-click: connect or copy.
    $menu = [Windows.Forms.ContextMenuStrip]@{ ShowImageMargin = $false }
    $mi = { param($text, [scriptblock]$do) $it = $menu.Items.Add($text); $it.Tag = $do; $it.Add_Click({ & $this.Tag }); $it }
    [void](& $mi 'Verbinden' { & $connect })
    [void](& $mi 'Verbinden, venster open laten' { & $connect -KeepOpen })
    [void]$menu.Items.Add('-')
    [void](& $mi "Kopiëren: ssh <naam>" { [Windows.Forms.Clipboard]::SetText("ssh $($st.Rows[$st.Sel].Host.Alias)") })
    $copyHost = & $mi 'Kopiëren: adres' { [Windows.Forms.Clipboard]::SetText("$($st.Rows[$st.Sel].Host.HostName)") }
    $menu.Add_Opening({ if ($st.Sel -lt 0 -or $st.Hover -lt 0) { $_.Cancel = $true; return }; $copyHost.Enabled = [bool]$st.Rows[$st.Sel].Host.HostName })
    $list.ContextMenuStrip = $menu

    $search.Add_TextChanged({ & $refilter })
    $dlg.Add_KeyDown({
        $e = $_; $k = $e.KeyCode
        if ($k -eq 'Escape') { if ($search.Text) { $search.Text = '' } else { $dlg.Close() } }
        elseif ($k -eq 'Down') { & $move 1 }
        elseif ($k -eq 'Up') { & $move -1 }
        elseif ($k -eq 'PageDown') { & $move 6 }
        elseif ($k -eq 'PageUp') { & $move -6 }
        elseif ($k -eq 'Enter') { & $connect -KeepOpen:$e.Shift }
        else { return }
        $e.Handled = $true; $e.SuppressKeyPress = $true
    })

    # ---------- loading (background runspace) and sync ----------
    $showStatus = {
        $hint.Left = $W - $pad - $hint.PreferredWidth; $status.Width = $hint.Left - $pad - (& $sz 16)
        if ($st.Error) { $status.Text = $st.Error; $status.ForeColor = $script:Pal['danger-ink']; $script:Tips.SetToolTip($status, $st.Error); return }
        $status.ForeColor = $script:Pal['text-muted']
        if ($st.Sync) { $status.Text = 'Bezig met ophalen uit AWS...'; return }
        $last = Get-SshSyncLast
        if (-not $st.HasInclude -and $st.HasAws) { $status.Text = 'Let op: Include config.d/*.conf staat niet in je config. Verversen uit AWS zet hem erin.'; $status.ForeColor = $script:Pal['warning-ink'] }
        else { $status.Text = "Laatste sync: $last" }
        $script:Tips.SetToolTip($status, $last)
    }
    $load = {
        if ($st.Handle) { return }
        $st.Loading = $true; $st.Error = $null; $st.Hosts = @(); $st.Rows = @(); $st.Idx = @(); & $layout
        $ps = [PowerShell]::Create()
        [void]$ps.AddScript({ param($lib, $t, $d) . $lib; Get-DevSshHostList $t $d }).AddArgument((Join-Path $PSScriptRoot 'devssh.ps1')).AddArgument($st.Target).AddArgument($Distro)
        $st.Job = $ps; $st.Handle = $ps.BeginInvoke(); $timer.Start()
    }
    $runSync = {
        if ($st.Sync) { return }
        $a = @('-NoProfile', '-NonInteractive', '-File', $SshSync, '-Quiet', '-Target', $st.Target)
        if ($Distro) { $a += '-Distro', $Distro }
        $st.Sync = Start-Process pwsh -ArgumentList $a -WindowStyle Hidden -PassThru
        $st.Error = $null
        Set-KmButtonText $syncBtn 'Bezig...'; $syncBtn.Enabled = $false; & $showStatus; $timer.Start()
    }
    $timer = [Windows.Forms.Timer]@{ Interval = 200 }
    $timer.Add_Tick({
        if ($st.Sync -and $st.Sync.HasExited) {
            $ok = $st.Sync.ExitCode -eq 0; $st.Sync = $null
            Set-KmButtonText $syncBtn 'Verversen uit AWS'; $syncBtn.Enabled = $true; $syncBtn.Left = $W - $pad - $syncBtn.Width
            if (-not $ok) { $st.Error = Get-SshSyncLast }
            & $showStatus
            if ($ok) { & $load }
        }
        if ($st.Handle -and $st.Handle.IsCompleted) {
            try {
                $res = $st.Job.EndInvoke($st.Handle) | Select-Object -Last 1
                $st.Hosts = @($res.Hosts); $st.HasInclude = $res.HasInclude; $st.HasAws = $res.HasAws
            } catch { $st.Error = "SSH-config lezen mislukt: $(if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message })" }
            $st.Job.Dispose(); $st.Job = $null; $st.Handle = $null; $st.Loading = $false
            & $refilter; & $showStatus
        }
        if (-not $st.Handle -and -not $st.Sync) { $timer.Stop() }
    })

    $dlg.Add_Shown({ [void]$search.Focus(); & $showStatus; & $load })
    [void]$dlg.ShowDialog($owner)
    $timer.Stop(); $timer.Dispose(); $menu.Dispose(); if ($st.Job) { $st.Job.Dispose() }
    $dlg.Dispose()
}
