# Shared logic for the devmenu menu, popup and editor.
# Dot-source this file; it never starts or stops anything on load.

$script:DevRoot  = $PSScriptRoot
# User data (config, logs, window state) lives outside the code, so the portable exe can replace the code freely.
$script:StateDir = if ($env:DEVMENU_HOME) { $env:DEVMENU_HOME } else { Join-Path $env:LOCALAPPDATA 'devmenu' }
$script:LogDir   = Join-Path $script:StateDir 'logs'
$script:RunDir   = Join-Path $script:StateDir 'run'
foreach ($d in $script:LogDir, $script:RunDir) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null } }

$script:ConfigPath = Join-Path $script:StateDir 'projects.psd1'

# Copy a sample config into the user folder the first time, so a new user sees what is possible.
function Initialize-DevFile([string]$Name) {
    $target = Join-Path $script:StateDir $Name
    if (-not (Test-Path $target)) { Copy-Item (Join-Path $script:DevRoot "samples\$Name") $target }
    $target
}

function Import-DevConfig {
    [void](Initialize-DevFile 'projects.psd1')
    $script:DevConfig = Import-PowerShellDataFile $script:ConfigPath
    # Comment block above the data, kept verbatim when the editor writes the file back.
    $script:ConfigHeader = @(foreach ($line in Get-Content $script:ConfigPath) { if ($line -match '^\s*(#|$)') { $line } else { break } })
    $script:Distro    = $script:DevConfig.Distro
}
Import-DevConfig

function Get-DevProjects { $script:DevConfig.Projects }

# ======================= editing projects.psd1 =======================

function ConvertTo-PsdString([string]$s) { "'" + ($s -replace "'", "''") + "'" }

# Serialize the project list back to psd1, keeping the comment header of the existing file.
function Export-DevConfig($Projects, [string]$Path = $script:ConfigPath) {
    $q = { param($s) ConvertTo-PsdString $s }
    $out = [Collections.Generic.List[string]]::new([string[]]$script:ConfigHeader)
    $out.Add('@{')
    $out.Add("    Distro   = $(& $q $script:DevConfig.Distro)")
    $out.Add('    Projects = @(')
    foreach ($p in $Projects) {
        $start = ($p.Start | ForEach-Object { & $q $_ }) -join ', '
        $ports = ($p.Ports | ForEach-Object { [int]$_ }) -join ', '
        $out.Add('        @{')
        $out.Add("            Key = $(& $q $p.Key); Label = $(& $q $p.Label); Host = $(& $q $p.Host)")
        $out.Add("            Dir = $(& $q $p.Dir)")
        $out.Add("            Desc = $(& $q $p.Desc)")
        $out.Add("            Start = @($start); Stop = $(& $q $p.Stop)")
        $out.Add("            Ports = @($ports); Docker = $(& $q $p.Docker)")
        $out.Add("            Url = $(& $q $p.Url)")
        $names = @($p.Links.Keys | Sort-Object)
        if ($names.Count -eq 0) { $out.Add('            Links = @{}') }
        elseif ($names.Count -eq 1) { $out.Add("            Links = @{ $(& $q $names[0]) = $(& $q $p.Links[$names[0]]) }") }
        else {
            $w = ($names | Measure-Object Length -Maximum).Maximum + 2
            $out.Add('            Links = @{')
            foreach ($n in $names) { $out.Add("                $((& $q $n).PadRight($w)) = $(& $q $p.Links[$n])") }
            $out.Add('            }')
        }
        $out.Add('        }')
    }
    $out.Add('    )')
    $out.Add('}')
    [IO.File]::WriteAllText($Path, ($out -join "`n") + "`n", [Text.UTF8Encoding]::new($false))
}

# Returns Dutch error messages; empty when the project is valid.
function Test-DevProject($P, $All) {
    $e = [Collections.Generic.List[string]]::new()
    $name = if ($P.Label) { $P.Label } else { '(nieuw project)' }
    if ($P.Key -notmatch '^[a-z0-9][a-z0-9-]*$') { $e.Add("${name}: key mag alleen kleine letters, cijfers en - bevatten.") }
    elseif (@($All | Where-Object { $_.Key -eq $P.Key }).Count -gt 1) { $e.Add("${name}: key '$($P.Key)' bestaat al.") }
    if (-not $P.Label.Trim()) { $e.Add("Een project heeft geen naam.") }
    if (-not $P.Dir.Trim()) { $e.Add("${name}: map is leeg.") }
    if ($P.Host -notin 'win', 'wsl') { $e.Add("${name}: host moet win of wsl zijn.") }
    foreach ($port in $P.Ports) { if ("$port" -notmatch '^\d+$' -or [int]$port -lt 1 -or [int]$port -gt 65535) { $e.Add("${name}: poort '$port' is geen geldig getal (1-65535).") } }
    if ($P.Docker -notmatch '^(none|compose|ddev:[A-Za-z0-9][A-Za-z0-9._-]*)$') { $e.Add("${name}: Docker moet none, compose of ddev:<naam> zijn.") }
    if ($P.Url -and $P.Url -notmatch '^https?://') { $e.Add("${name}: URL moet met http:// of https:// beginnen.") }
    foreach ($l in $P.Links.GetEnumerator()) { if ($l.Value -notmatch '^https?://') { $e.Add("${name}: link '$($l.Name)' moet met http:// of https:// beginnen.") } }
    if (@($P.Start | Where-Object { $_.Trim() }).Count -eq 0) { $e.Add("${name}: geef minstens een startcommando.") }
    # Rule from the projects.psd1 header: Stop must never delete data.
    if ($P.Stop -match 'down\s+.*-v\b|--volumes|ddev\s+delete|migrate:fresh|migrate:reset|db:wipe|rm\s+-[a-z]*r') { $e.Add("${name}: het stopcommando mag geen data verwijderen (geen down -v, ddev delete, migrate:fresh, db:wipe of rm -r).") }
    $e
}

# Validate, write via a temp file, back up the old file, reload.
function Save-DevProjects($Projects, [string]$Path = $script:ConfigPath) {
    $errors = @(foreach ($p in $Projects) { Test-DevProject $p $Projects })
    if ($errors.Count) { return $errors }
    $tmp = "$Path.tmp"
    Export-DevConfig $Projects $tmp
    try { [void](Import-PowerShellDataFile $tmp) } catch { Remove-Item $tmp; return @("Opslaan mislukt: het nieuwe bestand is ongeldig ($($_.Exception.Message)).") }
    Copy-Item $Path "$Path.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Move-Item $tmp $Path -Force
    if ($Path -eq $script:ConfigPath) { Import-DevConfig }
    @()
}

function Get-DevProject([string]$Key) {
    $p = $script:DevConfig.Projects | Where-Object { $_.Key -eq $Key }
    if (-not $p) { throw "Unknown project '$Key'" }
    $p
}

function Get-DevLogPath([string]$Key) { Join-Path $script:LogDir "$Key.log" }
function Get-DevRunPath([string]$Key) { Join-Path $script:RunDir "$Key.json" }

# C:\foo\bar -> /mnt/c/foo/bar
function ConvertTo-WslPath([string]$Path) {
    $drive = $Path.Substring(0, 1).ToLower()
    "/mnt/$drive" + ($Path.Substring(2) -replace '\\', '/')
}

function Write-DevLog([string]$Key, [string]$Text) {
    $line = "[devmenu $(Get-Date -Format 'HH:mm:ss')] $Text"
    # FileShare.ReadWrite so running processes can keep appending.
    $fs = [IO.File]::Open((Get-DevLogPath $Key), 'Append', 'Write', 'ReadWrite')
    try { $b = [Text.Encoding]::UTF8.GetBytes($line + "`r`n"); $fs.Write($b, 0, $b.Length) } finally { $fs.Dispose() }
}

# ---------- process bookkeeping ----------

function Read-DevRun([string]$Key) {
    $f = Get-DevRunPath $Key
    if (Test-Path $f) { Get-Content $f -Raw | ConvertFrom-Json } else { $null }
}

function Test-DevPidAlive($Entry) {
    $proc = Get-Process -Id $Entry.Pid -ErrorAction SilentlyContinue
    # Compare start time so a reused PID is not mistaken for ours.
    $proc -and $proc.StartTime.ToUniversalTime().Ticks -eq [long]$Entry.StartTicks
}

function Test-WslGroupAlive([int]$Pgid) {
    & wsl.exe -d $script:Distro -- kill -0 -- "-$Pgid" 2>$null
    $LASTEXITCODE -eq 0
}

function Get-WslPgids([string]$Key) {
    Get-ChildItem $script:RunDir -Filter "$Key.*.pgid" -ErrorAction SilentlyContinue |
        ForEach-Object { [int](Get-Content $_.FullName -Raw).Trim() }
}

function Get-DevLiveProcs([string]$Key) {
    $run = Read-DevRun $Key
    if ($run) { @($run.Procs | Where-Object { Test-DevPidAlive $_ }) } else { @() }
}

function Stop-DevTree([int]$ProcessId) {
    & taskkill.exe /PID $ProcessId /T /F 2>&1 | Out-Null
}

# Kill everything this project started (current or earlier menu session).
function Stop-DevProcesses($P) {
    $killed = 0
    if ($P.Host -eq 'wsl') {
        foreach ($g in Get-WslPgids $P.Key) {
            if (Test-WslGroupAlive $g) {
                & wsl.exe -d $script:Distro -- kill -TERM -- "-$g" 2>$null
                Start-Sleep -Milliseconds 1500
                if (Test-WslGroupAlive $g) { & wsl.exe -d $script:Distro -- kill -KILL -- "-$g" 2>$null }
                $killed++
            }
        }
        Remove-Item (Join-Path $script:RunDir "$($P.Key).*.pgid") -ErrorAction SilentlyContinue
    }
    foreach ($e in Get-DevLiveProcs $P.Key) { Stop-DevTree $e.Pid; $killed++ }
    if ($P.Host -eq 'win') {
        # Orphans: processes listening on our ports whose command line points into our dir.
        foreach ($o in Get-DevPortOwners $P) {
            if ($o.CommandLine -and $o.CommandLine -like "*$($P.Dir)*") { Stop-DevTree $o.ProcessId; $killed++ }
        }
    }
    Remove-Item (Get-DevRunPath $P.Key) -ErrorAction SilentlyContinue
    $killed
}

# ---------- status ----------

function Test-DevPort([int]$Port) {
    foreach ($h in '127.0.0.1', '::1') {
        $c = [Net.Sockets.TcpClient]::new([Net.Sockets.AddressFamily]$(if ($h -eq '::1') { 'InterNetworkV6' } else { 'InterNetwork' }))
        try {
            if ($c.ConnectAsync($h, $Port).Wait(250) -and $c.Connected) { return $true }
        } catch { } finally { $c.Dispose() }
    }
    $false
}

function Get-DevPortOwners($P) {
    foreach ($port in $P.Ports) {
        $conns = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
        foreach ($pid_ in ($conns.OwningProcess | Sort-Object -Unique)) {
            $cim = Get-CimInstance Win32_Process -Filter "ProcessId=$pid_" -ErrorAction SilentlyContinue
            [pscustomobject]@{ Port = $port; ProcessId = $pid_; Name = $cim.Name; CommandLine = $cim.CommandLine }
        }
    }
}

# One docker query per host for all projects (cheap enough for polling).
function Get-DevDockerSnapshot {
    $snap = @{ WinCompose = @(); WslNames = @(); WinDocker = $false }
    $out = & docker.exe ps --filter status=running --format '{{.Label "com.docker.compose.project.working_dir"}}' 2>$null
    if ($LASTEXITCODE -eq 0) { $snap.WinDocker = $true; $snap.WinCompose = @($out | Where-Object { $_ }) }
    $snap.WslNames = @(& wsl.exe -d $script:Distro -- docker ps --filter status=running --format '{{.Names}}' 2>$null)
    $snap
}

# Returns @{ State = up|partial|down; Detail = text }
function Get-DevStatus($P, $Docker = $null) {
    $procs = @(Get-DevLiveProcs $P.Key)
    $portsUp = @($P.Ports | Where-Object { Test-DevPort $_ })
    $dockerOk = $null
    if ($P.Docker -eq 'compose') {
        if (-not $Docker) { $Docker = Get-DevDockerSnapshot }
        $dockerOk = [bool]($Docker.WinCompose | Where-Object { $_ -eq $P.Dir })
    } elseif ($P.Docker -like 'ddev:*') {
        if (-not $Docker) { $Docker = Get-DevDockerSnapshot }
        $name = $P.Docker.Substring(5)
        $dockerOk = $Docker.WslNames -contains "ddev-$name-web"
    }
    $parts = @()
    if ($P.Ports.Count) { $parts += "poorten $($portsUp.Count)/$($P.Ports.Count)" }
    if ($null -ne $dockerOk) { $parts += "docker " + $(if ($dockerOk) { 'aan' } else { 'uit' }) }
    if ($procs.Count) { $parts += "$($procs.Count) proces(sen)" }

    $portsAll = $portsUp.Count -eq $P.Ports.Count
    $anyUp = $portsUp.Count -gt 0 -or $dockerOk -or $procs.Count -gt 0
    # Non-DDEV project with an open port but no process of ours: someone else holds the port
    # (another project, or a leftover that Start will clean up).
    if ($P.Docker -notlike 'ddev:*' -and $procs.Count -eq 0 -and $portsUp.Count -gt 0) {
        return @{ State = 'partial'; Running = $false; Procs = @(); Detail = "poort $($portsUp -join ',') bezet zonder eigen proces" }
    }
    $state = if (-not $anyUp) { 'down' }
             elseif ($portsAll -and ($dockerOk -ne $false) -and ($P.Ports.Count -or $dockerOk)) { 'up' }
             else { 'partial' }
    # Running: something of ours is up (own process tree or the project's containers).
    @{ State = $state; Running = ($procs.Count -gt 0 -or [bool]$dockerOk); Procs = $procs; Detail = ($parts -join ', ') }
}

# ---------- actions ----------

function Wait-DockerDesktop([string]$Key) {
    & docker.exe info *> $null
    if ($LASTEXITCODE -eq 0) { return $true }
    $exe = 'C:\Program Files\Docker\Docker\Docker Desktop.exe'
    if (-not (Test-Path $exe)) { Write-DevLog $Key 'Docker Desktop niet gevonden.'; return $false }
    Write-DevLog $Key 'Docker Desktop draait niet, wordt gestart...'
    Start-Process $exe | Out-Null
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 2
        & docker.exe info *> $null
        if ($LASTEXITCODE -eq 0) { Write-DevLog $Key 'Docker Desktop is klaar.'; return $true }
    }
    Write-DevLog $Key 'Docker Desktop kwam niet op binnen 2 minuten.'
    $false
}

function Start-DevProject($P) {
    $log = Get-DevLogPath $P.Key
    $status = Get-DevStatus $P
    if ($status.State -eq 'up' -and (Get-DevLiveProcs $P.Key).Count) {
        return "$($P.Label) draait al ($($status.Detail))."
    }
    # Leftovers from an earlier session: clean up instead of assuming it runs.
    Set-Content -LiteralPath $log -Value "===== start $($P.Label) $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') =====" -Encoding utf8
    $n = Stop-DevProcesses $P
    if ($n) { Write-DevLog $P.Key "$n achtergebleven proces(sen) van een eerdere sessie opgeruimd." }

    if ($P.Host -eq 'win') {
        $busy = @(Get-DevPortOwners $P | Where-Object { $_.Port -eq $P.Ports[0] })
        if ($busy) {
            $msg = "Poort $($P.Ports[0]) is bezet door $($busy[0].Name) (PID $($busy[0].ProcessId)); niet gestart."
            Write-DevLog $P.Key $msg; return $msg
        }
    }
    if ($P.Host -eq 'wsl' -and $P.Docker -eq 'none' -and $P.Ports.Count -and (Test-DevPort $P.Ports[0])) {
        $msg = "Poort $($P.Ports[0]) is al in gebruik (ander project?); niet gestart."
        Write-DevLog $P.Key $msg; return $msg
    }
    if ($P.Docker -eq 'compose' -and -not (Wait-DockerDesktop $P.Key)) { return 'Docker is niet beschikbaar; niet gestart.' }

    $procs = @()
    $i = 0
    foreach ($cmd in $P.Start) {
        Write-DevLog $P.Key "> $cmd"
        if ($P.Host -eq 'win') {
            # cmd.exe redirection shares the file, so several commands can append to one log.
            $inner = "cd /d `"$($P.Dir)`" && $cmd >> `"$log`" 2>&1"
            $proc = Start-Process cmd.exe -ArgumentList '/d', '/s', '/c', "`"$inner`"" -WindowStyle Hidden -PassThru
        } else {
            $wslLog  = ConvertTo-WslPath $log
            $pgidF   = ConvertTo-WslPath (Join-Path $script:RunDir "$($P.Key).$i.pgid")
            $runner  = Join-Path $script:RunDir "$($P.Key).$i.sh"
            $dirQ    = $P.Dir -replace "'", "'\''"
            $sh = @(
                '#!/bin/bash'
                '[ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1'
                "cd '$dirQ' || { echo 'cd failed' >> '$wslLog'; exit 1; }"
                'set -m   # own process group for the job, so stop can kill the whole tree'
                "( $cmd ) >> '$wslLog' 2>&1 < /dev/null &"
                "echo `$! > '$pgidF'"
                'wait $!'
            ) -join "`n"
            [IO.File]::WriteAllText($runner, $sh + "`n")
            $proc = Start-Process wsl.exe -ArgumentList '-d', $script:Distro, '--', 'bash', (ConvertTo-WslPath $runner) -WindowStyle Hidden -PassThru
        }
        $procs += @{ Pid = $proc.Id; StartTicks = $proc.StartTime.ToUniversalTime().Ticks; Cmd = $cmd }
        $i++
    }
    @{ Key = $P.Key; Started = (Get-Date).ToString('s'); Procs = $procs } | ConvertTo-Json -Depth 4 |
        Set-Content -LiteralPath (Get-DevRunPath $P.Key) -Encoding utf8
    "$($P.Label) gestart op de achtergrond; log: $log"
}

function Stop-DevProject($P) {
    Write-DevLog $P.Key "===== stop $($P.Label) ====="
    $n = Stop-DevProcesses $P
    Write-DevLog $P.Key "$n procesboom/-groep(en) gestopt."
    if ($P.Stop) {
        Write-DevLog $P.Key "> $($P.Stop)"
        $log = Get-DevLogPath $P.Key
        if ($P.Host -eq 'win') {
            & cmd.exe /d /s /c "`"cd /d `"$($P.Dir)`" && $($P.Stop) >> `"$log`" 2>&1`""
        } else {
            $dirQ = $P.Dir -replace "'", "'\''"
            & wsl.exe -d $script:Distro -- bash -lc "cd '$dirQ' && $($P.Stop) >> '$(ConvertTo-WslPath $log)' 2>&1"
        }
    }
    Write-DevLog $P.Key 'gestopt.'
    "$($P.Label) gestopt."
}

function Invoke-DevAction([string]$Key, [string]$Action) {
    $p = Get-DevProject $Key
    switch ($Action) {
        'start'  { Start-DevProject $p }
        'stop'   { Stop-DevProject $p }
        'status' { $s = Get-DevStatus $p; "$($p.Label): $($s.State) ($($s.Detail))" }
        'logs'   { $l = Get-DevLogPath $Key; if (Test-Path $l) { Get-Content $l -Tail 80 } else { 'Nog geen log.' } }
        default  { throw "Unknown action '$Action' (start|stop|status|logs)" }
    }
}
