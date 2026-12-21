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
function Get-DevGroups { $script:DevConfig.Groups | Where-Object { $_ } }   # wrap calls in @()

# ======================= editing projects.psd1 =======================

function ConvertTo-PsdString([string]$s) { "'" + ($s -replace "'", "''") + "'" }

# One project as psd1 lines, indented by $Indent spaces (used for the file and for copy/paste).
function Format-DevProject($P, [int]$Indent = 8) {
    $q = { param($s) ConvertTo-PsdString $s }
    $i0 = ' ' * $Indent; $i1 = ' ' * ($Indent + 4); $i2 = ' ' * ($Indent + 8)
    $start = ($P.Start | ForEach-Object { & $q $_ }) -join ', '
    $ports = ($P.Ports | ForEach-Object { [int]$_ }) -join ', '
    "$i0@{"
    "${i1}Key = $(& $q $P.Key); Label = $(& $q $P.Label); Host = $(& $q $P.Host)"
    "${i1}Dir = $(& $q $P.Dir)"
    "${i1}Desc = $(& $q $P.Desc)"
    "${i1}Start = @($start); Stop = $(& $q $P.Stop)"
    "${i1}Ports = @($ports); Docker = $(& $q $P.Docker)"
    "${i1}Url = $(& $q $P.Url)"
    $names = @($P.Links.Keys | Sort-Object)
    if ($names.Count -eq 0) { "${i1}Links = @{}" }
    elseif ($names.Count -eq 1) { "${i1}Links = @{ $(& $q $names[0]) = $(& $q $P.Links[$names[0]]) }" }
    else {
        $w = ($names | Measure-Object Length -Maximum).Maximum + 2
        "${i1}Links = @{"
        foreach ($n in $names) { "$i2$((& $q $n).PadRight($w)) = $(& $q $P.Links[$n])" }
        "$i1}"
    }
    "$i0}"
}

# Serialize projects (and groups) back to psd1, keeping the comment header of the existing file.
function Export-DevConfig($Projects, [string]$Path = $script:ConfigPath, $Groups = @(Get-DevGroups)) {
    $q = { param($s) ConvertTo-PsdString $s }
    $out = [Collections.Generic.List[string]]::new([string[]]$script:ConfigHeader)
    $out.Add('@{')
    $out.Add("    Distro   = $(& $q $script:DevConfig.Distro)")
    $out.Add('    Projects = @(')
    foreach ($p in $Projects) { foreach ($l in Format-DevProject $p) { $out.Add($l) } }
    $out.Add('    )')
    if (@($Groups).Count) {
        # Groups start their members in this order and stop them in reverse.
        $out.Add('    Groups   = @(')
        foreach ($g in $Groups) {
            $out.Add("        @{ Key = $(& $q $g.Key); Label = $(& $q $g.Label); Members = @($(($g.Members | ForEach-Object { & $q $_ }) -join ', ')) }")
        }
        $out.Add('    )')
    }
    $out.Add('}')
    [IO.File]::WriteAllText($Path, ($out -join "`n") + "`n", [Text.UTF8Encoding]::new($false))
}

function Test-DevGroup($G, $AllGroups, $Projects) {
    $e = [Collections.Generic.List[string]]::new()
    $name = if ($G.Label) { $G.Label } else { '(nieuwe groep)' }
    if ($G.Key -notmatch '^[a-z0-9][a-z0-9-]*$') { $e.Add("Groep ${name}: key mag alleen kleine letters, cijfers en - bevatten.") }
    elseif (@($AllGroups | Where-Object { $_.Key -eq $G.Key }).Count -gt 1) { $e.Add("Groep ${name}: key '$($G.Key)' bestaat al.") }
    if (-not "$($G.Label)".Trim()) { $e.Add('Een groep heeft geen naam.') }
    if (@($G.Members).Count -lt 1) { $e.Add("Groep ${name}: kies minstens een project.") }
    foreach ($m in $G.Members) { if ($m -notin @($Projects.Key)) { $e.Add("Groep ${name}: project '$m' bestaat niet.") } }
    $e
}

# A pasted project block -> project hashtable. Import-PowerShellDataFile only accepts data, never code.
function ConvertFrom-DevProjectText([string]$Text) {
    $tmp = Join-Path $script:RunDir "paste-$PID.psd1"
    try {
        [IO.File]::WriteAllText($tmp, "@{ P = $Text`n}", [Text.UTF8Encoding]::new($false))
        $p = (Import-PowerShellDataFile $tmp).P
    } catch { throw 'Geen geldig projectblok: alleen gegevens zijn toegestaan, geen code of variabelen.' }
    finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
    if ($p -isnot [hashtable] -or -not $p.Key) { throw 'Geen geldig projectblok: verwacht @{ Key = ...; Label = ... }.' }
    @{ Key = "$($p.Key)"; Label = "$($p.Label)"; Host = $(if ($p.Host) { "$($p.Host)" } else { 'win' }); Dir = "$($p.Dir)"; Desc = "$($p.Desc)"
       Start = @($p.Start); Stop = "$($p.Stop)"; Ports = @($p.Ports); Docker = $(if ($p.Docker) { "$($p.Docker)" } else { 'none' }); Url = "$($p.Url)"
       Links = $(if ($p.Links -is [hashtable]) { $p.Links } else { @{} }) }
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
function Save-DevProjects($Projects, [string]$Path = $script:ConfigPath, $Groups = @(Get-DevGroups)) {
    $errors = @(foreach ($p in $Projects) { Test-DevProject $p $Projects }) + @(foreach ($g in $Groups) { Test-DevGroup $g $Groups $Projects })
    if ($errors.Count) { return $errors }
    $tmp = "$Path.tmp"
    Export-DevConfig $Projects $tmp $Groups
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

# DDEV project name from Docker = 'ddev:<name>'; $null for other projects. Its containers are named ddev-<name>-<service>.
function Get-DevDdevName($P) { if ($P.Docker -like 'ddev:*') { $P.Docker.Substring(5) } }

# ---------- CPU and memory of WSL projects ----------

# docker stats takes ~2 s, so it runs as a separate process while the status checks go on.
# Returns $null when no DDEV project has its web container up.
function Start-DevDockerStats($Projects, $Docker) {
    # All containers of the DDEV projects whose web container is up (web, db, redis, ...).
    $names = foreach ($p in $Projects) {
        $n = Get-DevDdevName $p
        if ($n -and $Docker.WslNames -contains "ddev-$n-web") { $Docker.WslNames | Where-Object { $_.StartsWith("ddev-$n-") } }
    }
    if (-not $names) { return $null }
    $psi = [Diagnostics.ProcessStartInfo]::new('wsl.exe')
    foreach ($a in @('-d', $script:Distro, '-e', 'docker', 'stats', '--no-stream', '--format', '{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}') + @($names)) { $psi.ArgumentList.Add($a) }
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $proc = [Diagnostics.Process]::Start($psi)
    @{ Proc = $proc; Out = $proc.StandardOutput.ReadToEndAsync() }
}

function ConvertFrom-DevSize([string]$Text) {
    if ($Text -notmatch '^\s*([\d.]+)\s*([KMG]?i?B)') { return 0L }
    $mul = @{ B = 1; KB = 1e3; MB = 1e6; GB = 1e9; KIB = 1KB; MIB = 1MB; GIB = 1GB }[$Matches[2].ToUpper()]
    [long]([double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture) * $mul)
}

# Per running WSL project: Cpu = CPU seconds of its own process groups (cumulative, like the Windows tree),
# CpuPct = current CPU of its DDEV containers as a share of the whole machine, Mem = bytes of both.
function Get-DevWslStats($Projects, $DockerStats = $null) {
    $res = @{}
    if (-not $Projects.Count) { return $res }
    $groups = @{}
    foreach ($line in (& wsl.exe -d $script:Distro -e ps -eo 'pgid=,times=,rss=' 2>$null)) {
        $f = -split $line; if ($f.Count -lt 3) { continue }
        $g = $groups[$f[0]]; if (-not $g) { $g = $groups[$f[0]] = @{ Cpu = 0.0; Mem = 0L } }
        $g.Cpu += [double]$f[1]; $g.Mem += [long]$f[2] * 1KB
    }
    $containers = @{}
    if ($DockerStats -and $DockerStats.Proc.WaitForExit(8000)) {
        foreach ($line in ($DockerStats.Out.Result -split "`n")) {
            $f = $line.Trim() -split '\|'; if ($f.Count -lt 3) { continue }
            $containers[$f[0]] = @{ Pct = [double]::Parse($f[1].TrimEnd('%'), [Globalization.CultureInfo]::InvariantCulture) / [Environment]::ProcessorCount; Mem = ConvertFrom-DevSize $f[2] }
        }
    } elseif ($DockerStats) { try { $DockerStats.Proc.Kill() } catch { } }
    foreach ($p in $Projects) {
        $s = @{ Cpu = 0.0; CpuPct = $null; Mem = 0L }
        foreach ($id in Get-WslPgids $p.Key) { $g = $groups["$id"]; if ($g) { $s.Cpu += $g.Cpu; $s.Mem += $g.Mem } }
        if ($n = Get-DevDdevName $p) {
            $prefix = "ddev-$n-"
            foreach ($n in $containers.Keys) { if ($n.StartsWith($prefix)) { $s.CpuPct += $containers[$n].Pct; $s.Mem += $containers[$n].Mem } }
        }
        $res[$p.Key] = $s
    }
    $res
}

# Returns @{ State = up|partial|down; Running; Procs; PortsUp; Detail = text }
function Get-DevStatus($P, $Docker = $null) {
    $procs = @(Get-DevLiveProcs $P.Key)
    $portsUp = @($P.Ports | Where-Object { Test-DevPort $_ })
    $dockerOk = $null
    if ($P.Docker -eq 'compose') {
        if (-not $Docker) { $Docker = Get-DevDockerSnapshot }
        $dockerOk = [bool]($Docker.WinCompose | Where-Object { $_ -eq $P.Dir })
    } elseif ($name = Get-DevDdevName $P) {
        if (-not $Docker) { $Docker = Get-DevDockerSnapshot }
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
        return @{ State = 'partial'; Running = $false; Procs = @(); PortsUp = $portsUp; Detail = "poort $($portsUp -join ',') bezet zonder eigen proces" }
    }
    $state = if (-not $anyUp) { 'down' }
             elseif ($portsAll -and ($dockerOk -ne $false) -and ($P.Ports.Count -or $dockerOk)) { 'up' }
             else { 'partial' }
    # Running: something of ours is up (own process tree or the project's containers).
    @{ State = $state; Running = ($procs.Count -gt 0 -or [bool]$dockerOk); Procs = $procs; PortsUp = $portsUp; Detail = ($parts -join ', '); Http = $null }
}

# ---------- port conflicts ----------

# Busy ports among $Ports as @{ Port; ProcessId; Name; CommandLine }. The quick listener table finds the busy
# Windows ports; only those go through the slow owner lookup. A port that answers without a Windows listener
# (a WSL process in mirrored mode) gets ProcessId 0 and no name. $Answering: ports known to answer (the
# popup's last status), which saves a connect test per free port; $null = test them here.
function Get-DevPortListeners([int[]]$Ports, [int[]]$Answering = $null) {
    $active = @([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port)
    $winBusy = @($Ports | Where-Object { $_ -in $active })
    $found = if ($winBusy.Count) { @(Get-DevPortOwners @{ Ports = $winBusy }) } else { @() }
    $found
    foreach ($port in $Ports) {
        if ($port -in @($found.Port)) { continue }
        $busy = if ($null -ne $Answering) { $port -in $Answering } else { Test-DevPort $port }
        if ($busy) { [pscustomobject]@{ Port = $port; ProcessId = 0; Name = ''; CommandLine = '' } }
    }
}

# Who holds the ports $P needs. $Status: key -> Get-DevStatus result (only Running and Procs are used);
# $Listeners: the busy ports of $P (Get-DevPortListeners). Pure, so it can be tested with made-up data.
# Returns @{ Projects = @(@{ Project; Ports }); Unknown = @(@{ Port; ProcessId; Name }) }.
function Get-DevPortConflicts($P, $Projects, [hashtable]$Status, $Listeners) {
    $others = @($Projects | Where-Object { $_.Key -ne $P.Key })
    $own = { param($q) $s = $Status[$q.Key]; [bool]($s -and @($s.Procs).Count) }
    $run = { param($q) $s = $Status[$q.Key]; [bool]($s -and $s.Running) }
    $inDir = { param($q, $l) $q.Host -eq 'win' -and $q.Dir -and $l.CommandLine -and $l.CommandLine -like "*$($q.Dir)*" }
    $held = [ordered]@{}
    $add = { param($q, [int]$port)
        if (-not $held.Contains($q.Key)) { $held[$q.Key] = [Collections.Generic.List[int]]::new() }
        if (-not $held[$q.Key].Contains($port)) { $held[$q.Key].Add($port) } }
    $unknown = [Collections.Generic.List[object]]::new()
    foreach ($port in @($P.Ports | ForEach-Object { [int]$_ } | Select-Object -Unique)) {
        $cands = @($others | Where-Object { @($_.Ports | ForEach-Object { [int]$_ }) -contains $port })
        $ls = @($Listeners | Where-Object { [int]$_.Port -eq $port })
        if (-not $ls.Count) {
            # Free right now: only a project that is still starting (own processes, port not up yet) claims it.
            foreach ($q in $cands) { if (& $own $q) { & $add $q $port } }
            continue
        }
        foreach ($l in $ls) {
            # Projects can share a folder (and so a compose project): narrow by command line, then prefer the
            # project with its own processes over one that only looks running because of shared containers.
            $byDir = @($cands | Where-Object { & $inDir $_ $l })
            $pool = if ($byDir.Count) { $byDir } else { $cands }
            $pick = @($pool | Where-Object { & $own $_ })
            if (-not $pick.Count) { $pick = @($pool | Where-Object { & $run $_ }) }
            if (-not $pick.Count) { $pick = $byDir }   # a leftover of a project that is not running
            if ($pick.Count) { foreach ($q in $pick) { & $add $q $port }; continue }
            if (& $inDir $P $l) { continue }           # our own leftover: Start-DevProject cleans it up
            if (-not @($unknown | Where-Object { $_.Port -eq $port -and $_.ProcessId -eq [int]$l.ProcessId }).Count) {
                $unknown.Add(@{ Port = $port; ProcessId = [int]$l.ProcessId; Name = "$($l.Name)" })
            }
        }
    }
    @{ Projects = @(foreach ($k in $held.Keys) { @{ Project = ($others | Where-Object Key -eq $k | Select-Object -First 1); Ports = @($held[$k]) } })
       Unknown = @($unknown) }
}

# Live variant for the terminal menu and the popup. $Status may hold statuses already known (the popup's);
# missing ones are looked up for the projects that share a port with $P. With the popup's status of $P its
# PortsUp is used instead of connect tests, so a click stays quick.
function Find-DevPortConflicts($P, [hashtable]$Status = @{}) {
    $ports = @($P.Ports | ForEach-Object { [int]$_ })
    if (-not $ports.Count) { return @{ Projects = @(); Unknown = @() } }
    $all = @(Get-DevProjects)
    $st = @{} + $Status
    $docker = $null
    foreach ($q in $all) {
        if ($q.Key -eq $P.Key -or $st.ContainsKey($q.Key)) { continue }
        if (-not @($q.Ports | Where-Object { [int]$_ -in $ports }).Count) { continue }
        if (-not $docker -and $q.Docker -ne 'none') { $docker = Get-DevDockerSnapshot }
        $st[$q.Key] = Get-DevStatus $q $docker
    }
    $answering = $null   # (no if-expression: an empty array would unroll to $null)
    if ($st[$P.Key] -and $null -ne $st[$P.Key].PortsUp) { $answering = [int[]]@($st[$P.Key].PortsUp) }
    Get-DevPortConflicts $P $all $st @(Get-DevPortListeners $ports $answering)
}

# "a", "a en b", "a, b en c"
function Join-DevNl($Items) {
    $i = @($Items)
    if ($i.Count -le 1) { "$($i -join '')" } else { ($i[0..($i.Count - 2)] -join ', ') + " en $($i[-1])" }
}

function Format-DevPortOwner($U) {
    if (-not $U.Name) { return 'een onbekend proces' }
    $pidTxt = if ($U.ProcessId) { "PID $($U.ProcessId)" }
    if ($U.Name -match '^wslrelay') { "een proces in WSL ($((@($U.Name, $pidTxt) | Where-Object { $_ }) -join ', '))" }
    elseif ($pidTxt) { "$($U.Name) ($pidTxt)" } else { $U.Name }
}

# An unknown port owner the devmenu may end: a known PID, not System/Idle and not the WSL port relay
# (ending wslrelay breaks localhost for all of WSL without stopping the process behind it).
function Test-DevPortOwnerStoppable($U) {
    $U.ProcessId -gt 4 -and $U.ProcessId -ne $PID -and $U.Name -and $U.Name -notmatch '^(wslrelay|System$|Idle$)'
}

# Dutch prompt for a conflict: @{ Text; Choice; Stop; Kill; Ports }. Choice is the label of the "go" button
# ("X en node.exe (PID 1) stoppen en P starten", or "Toch starten" when nothing can be stopped), Stop the projects
# and Kill the unknown processes (@{ ProcessId; Name }) to end first, Ports the ports to wait for. $null without a conflict.
function Format-DevPortConflict($P, $Conflict) {
    $holders = @($Conflict.Projects); $unknown = @($Conflict.Unknown)
    if (-not $holders.Count -and -not $unknown.Count) { return $null }
    $portTxt = { param($ports) "poort $(Join-DevNl $ports)" }   # in the order of $P.Ports: main port first
    $lines = @()
    if ($holders.Count -eq 1) {
        $ports = @($holders[0].Ports)
        $lines += "$($P.Label) gebruikt $(& $portTxt $ports), die nu in gebruik $(if ($ports.Count -gt 1) { 'zijn' } else { 'is' }) door $($holders[0].Project.Label)."
    } elseif ($holders.Count) {
        $lines += "$($P.Label) gebruikt poorten die nu in gebruik zijn: $(Join-DevNl @($holders | ForEach-Object { "$(& $portTxt $_.Ports) door $($_.Project.Label)" }))."
    }
    $kill = [ordered]@{}   # "pid" -> @{ ProcessId; Name; Ports }
    foreach ($u in $unknown) {
        $ok = Test-DevPortOwnerStoppable $u
        $tail = if ($ok) { 'Dat proces hoort bij geen project.' } else { 'Dat proces hoort bij geen project en het devmenu kan het niet stoppen.' }
        $lines += if ($holders.Count) { "Poort $($u.Port) is ook bezet door $(Format-DevPortOwner $u). $tail" }
                  else { "$($P.Label) gebruikt poort $($u.Port), die nu bezet is door $(Format-DevPortOwner $u). $tail" }
        if ($ok) {
            $id = "$($u.ProcessId)"   # string key: an int would index the ordered dictionary by position
            if (-not $kill.Contains($id)) { $kill[$id] = @{ ProcessId = [int]$u.ProcessId; Name = $u.Name; Ports = [Collections.Generic.List[int]]::new() } }
            $kill[$id].Ports.Add([int]$u.Port)
        }
    }
    $lines += 'Wat wil je doen?'
    $kills = @($kill.Values)
    $names = @($holders | ForEach-Object { $_.Project.Label }) + @($kills | ForEach-Object { "$($_.Name) (PID $($_.ProcessId))" })
    $choice = if ($names.Count) { "$(Join-DevNl $names) stoppen en $($P.Label) starten" } else { 'Toch starten' }
    @{ Text = ($lines -join ' '); Choice = $choice; Stop = @($holders | ForEach-Object { $_.Project })
       Kill = @($kills | ForEach-Object { @{ ProcessId = $_.ProcessId; Name = $_.Name } })
       Ports = @(@($holders | ForEach-Object { $_.Ports }) + @($kills | ForEach-Object { $_.Ports }) | Sort-Object -Unique) }
}

# Ends the unknown port owners from Format-DevPortConflict. Skips a PID that now belongs to another program.
function Stop-DevPortOwners($Kill) {
    foreach ($k in @($Kill)) {
        $proc = Get-Process -Id $k.ProcessId -ErrorAction SilentlyContinue
        if (-not $proc -or ($k.Name -notin "$($proc.ProcessName).exe", $proc.ProcessName)) { continue }
        Stop-Process -Id $k.ProcessId -Force -ErrorAction Stop
    }
}

# Waits until none of $Ports answers any more. $true when they are free within $TimeoutSec.
function Wait-DevPortsFree([int[]]$Ports, [int]$TimeoutSec = 60) {
    $until = (Get-Date).AddSeconds($TimeoutSec)
    while ($true) {
        if (-not @($Ports | Where-Object { Test-DevPort $_ }).Count) { return $true }
        if ((Get-Date) -ge $until) { return $false }
        Start-Sleep -Milliseconds 500
    }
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

# ======================= work functions: git, clean, browser, editors, tickets =======================

# Windows-side path of a project folder (WSL folders via \\wsl.localhost).
function Convert-DevHostPath([string]$HostName, [string]$Dir) {
    if ($HostName -eq 'win') { $Dir } else { "\\wsl.localhost\$($script:Distro)" + ($Dir -replace '/', '\') }
}
function Get-DevHostPath($P) { Convert-DevHostPath $P.Host $P.Dir }

# Dependency and build folders that file searches never enter.
$script:DevSkipDirs = 'node_modules', '.git', 'bin', 'obj', 'vendor', '.ddev', 'dist'

# Files matching $Include up to $Depth levels deep, skipping $script:DevSkipDirs.
function Find-DevFiles([string]$Root, [string[]]$Include, [int]$Depth = 4) {
    $skip = $script:DevSkipDirs
    $queue = [Collections.Generic.Queue[object]]::new(); $queue.Enqueue(@($Root, 0))
    while ($queue.Count) {
        $dir, $level = $queue.Dequeue()
        foreach ($i in $Include) { Get-ChildItem -LiteralPath $dir -Filter $i -File -ErrorAction SilentlyContinue }
        if ($level -lt $Depth) {
            foreach ($d in Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue) { if ($d.Name -notin $skip) { $queue.Enqueue(@($d.FullName, ($level + 1))) } }
        }
    }
}

function Invoke-DevGit($P, [string[]]$GitArgs) {
    $out = if ($P.Host -eq 'win') { & git.exe -C $P.Dir @GitArgs 2>&1 } else { & wsl.exe -d $script:Distro -e git -C $P.Dir @GitArgs 2>&1 }
    @($out | ForEach-Object { "$_" })
}

# Branch, changed files and ahead/behind from local data only (no fetch). $null when it is no git repo.
function Get-DevGitStatus($P) {
    $out = Invoke-DevGit $P '--no-optional-locks', 'status', '--porcelain=v2', '--branch'
    if ($LASTEXITCODE -ne 0) { return $null }
    $g = @{ Branch = ''; Upstream = ''; Ahead = 0; Behind = 0; Changed = 0 }
    foreach ($l in $out) {
        if ($l -match '^# branch\.head (.+)$') { $g.Branch = $Matches[1] }
        elseif ($l -match '^# branch\.upstream (.+)$') { $g.Upstream = $Matches[1] }
        elseif ($l -match '^# branch\.ab \+(\d+) -(\d+)$') { $g.Ahead = [int]$Matches[1]; $g.Behind = [int]$Matches[2] }
        elseif ($l -match '^[12u?] ') { $g.Changed++ }
    }
    $g
}

# Fetch, or pull fast-forward only with a clean working tree. Never merge, rebase, reset or push.
function Invoke-DevGitSync($P, [ValidateSet('fetch', 'pull')][string]$Mode) {
    Write-DevLog $P.Key "> git $Mode$(if ($Mode -eq 'pull') { ' --ff-only' })"
    $g = Get-DevGitStatus $P
    if (-not $g) { $msg = 'Geen git-repo.'; Write-DevLog $P.Key $msg; return $msg }
    if ($Mode -eq 'pull' -and $g.Changed) {
        $msg = "Pull overgeslagen: $($g.Changed) gewijzigd(e) bestand(en) in de werkmap."
        Write-DevLog $P.Key $msg; return $msg
    }
    $out = Invoke-DevGit $P $(if ($Mode -eq 'pull') { 'pull', '--ff-only' } else { 'fetch' })
    $ok = $LASTEXITCODE -eq 0
    foreach ($l in $out) { Write-DevLog $P.Key "  $l" }
    $msg = "git $Mode $(if ($ok) { 'gelukt' } else { 'mislukt' })."
    Write-DevLog $P.Key $msg; $msg
}

# bin/obj folders next to the project's own .csproj files; $null for a non-.NET project.
function Get-DevCleanTargets($P) {
    if ($P.Host -eq 'wsl') {
        # Walking a WSL tree over \\wsl.localhost is slow; let find do it inside WSL.
        $prune = @('('; $script:DevSkipDirs | ForEach-Object { '-name', $_, '-o' } | Select-Object -SkipLast 1; ')')
        $found = & wsl.exe -d $script:Distro -e find $P.Dir -maxdepth 5 @prune -prune -o -name '*.csproj' -printf '%h\n' 2>$null
        $projDirs = @($found | Where-Object { $_ } | Sort-Object -Unique | ForEach-Object { Convert-DevHostPath 'wsl' $_ })
    } else {
        $projDirs = @(Find-DevFiles $P.Dir '*.csproj' | ForEach-Object DirectoryName | Sort-Object -Unique)
    }
    if (-not $projDirs.Count) { return $null }
    # Unary comma: a .NET project without build output still returns an (empty) array, not $null.
    $dirs = foreach ($pd in $projDirs) { foreach ($n in 'bin', 'obj') { $d = Join-Path $pd $n; if (Test-Path -LiteralPath $d) { $d } } }
    , @($dirs | Sort-Object -Unique)
}

function Invoke-DevClean($P) {
    $targets = Get-DevCleanTargets $P
    if ($null -eq $targets) { $msg = 'Geen .NET-project: niets opgeschoond.'; Write-DevLog $P.Key $msg; return $msg }
    Stop-DevProject $P | Out-Null
    if ($P.Host -eq 'win') { & dotnet build-server shutdown *> $null } else { & wsl.exe -d $script:Distro -- bash -lc 'dotnet build-server shutdown' *> $null }
    $removed = 0
    foreach ($t in $targets) {
        # Only folders named bin/obj inside the project folder.
        if ((Split-Path $t -Leaf) -notin 'bin', 'obj' -or -not $t.StartsWith((Get-DevHostPath $P), 'OrdinalIgnoreCase')) { continue }
        try { Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction Stop; $removed++ } catch { }
    }
    $msg = Start-DevProject $P
    Write-DevLog $P.Key "Clean: build-server gestopt, $removed van $($targets.Count) bin/obj-map(pen) verwijderd, opnieuw gestart."
    $msg
}

# Number of open/in-progress storybloq tickets; 0 without .story.
function Get-DevTicketCount($P) {
    $dir = Join-Path (Get-DevHostPath $P) '.story\tickets'
    if (-not (Test-Path -LiteralPath $dir)) { return 0 }
    # A text match instead of parsing every file: one read per ticket, also over \\wsl.localhost.
    @(Select-String -Path (Join-Path $dir '*.json') -Pattern '"status"\s*:\s*"(open|inprogress)"' -List -ErrorAction SilentlyContinue).Count
}

# Default browser with its private-window flag; falls back to Edge InPrivate.
function Get-DevPrivateBrowser {
    $progId = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice' -ErrorAction SilentlyContinue).ProgId
    $cmd = if ($progId) { (Get-ItemProperty "Registry::HKEY_CLASSES_ROOT\$progId\shell\open\command" -ErrorAction SilentlyContinue).'(default)' }
    $exe = if ($cmd -match '^"([^"]+)"') { $Matches[1] } elseif ($cmd) { ($cmd -split ' ')[0] }
    $flag = switch -Regex ("$exe") { 'firefox' { '-private-window' } 'msedge' { '--inprivate' } 'opera' { '--private' } 'chrome|brave|vivaldi|chromium' { '--incognito' } default { $null } }
    if (-not $flag -or -not (Test-Path -LiteralPath "$exe")) {
        $exe = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
        $flag = '--inprivate'
    }
    @{ Exe = $exe; Flag = $flag }
}

function Open-DevPrivate([string]$Url) {
    $b = Get-DevPrivateBrowser
    if ($b.Exe) { Start-Process $b.Exe -ArgumentList $b.Flag, $Url | Out-Null }
}

# Installed editors (path or $null), looked up once per session.
function Get-DevEditors {
    if ($script:DevEditors) { return $script:DevEditors }
    $first = { param($list) $list | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1 }
    $code = & $first @((Get-Command code.cmd -ErrorAction SilentlyContinue).Source, "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd", "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd")
    $rider = & $first @(@((Get-Command rider64.exe -ErrorAction SilentlyContinue).Source, "$env:LOCALAPPDATA\JetBrains\Toolbox\scripts\rider.cmd") +
                        @(Get-ChildItem "$env:ProgramFiles\JetBrains\*Rider*\bin\rider64.exe", "$env:LOCALAPPDATA\Programs\*Rider*\bin\rider64.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object FullName))
    $script:DevEditors = @{ Code = $code; Rider = $rider }
    $script:DevEditors
}

function Open-DevEditor($P, [ValidateSet('code', 'rider')][string]$Editor) {
    $e = Get-DevEditors
    if ($Editor -eq 'code') {
        $args2 = if ($P.Host -eq 'wsl') { "--remote wsl+$($script:Distro) `"$($P.Dir)`"" } else { "`"$($P.Dir)`"" }
        Start-Process $e.Code -ArgumentList $args2 -WindowStyle Hidden | Out-Null
    } else {
        $sln = Find-DevFiles $P.Dir '*.sln', '*.slnx' 2 | Select-Object -First 1
        Start-Process $e.Rider -ArgumentList "`"$(if ($sln) { $sln.FullName } else { $P.Dir })`"" | Out-Null
    }
}

# Terminal in the project folder running `claude "/tickets"`.
function Open-DevTickets($P) {
    $wt = (Get-Command wt.exe -ErrorAction SilentlyContinue).Source
    if ($P.Host -eq 'win') {
        $inner = "pwsh -NoExit -Command `"claude '/tickets'`""
        if ($wt) { Start-Process $wt -ArgumentList "-d `"$($P.Dir)`" $inner" | Out-Null }
        else { Start-Process pwsh -WorkingDirectory $P.Dir -ArgumentList '-NoExit', '-Command', "claude '/tickets'" | Out-Null }
    } else {
        $inner = "wsl.exe -d $($script:Distro) --cd `"$($P.Dir)`" -- bash -lic `"claude /tickets`""
        if ($wt) { Start-Process $wt -ArgumentList $inner | Out-Null } else { Start-Process cmd.exe -ArgumentList "/c $inner" | Out-Null }
    }
}

# ======================= groups, health, docker, autostart =======================

# Start members in order (waiting for each main port, max 90 s) or stop them in reverse order.
function Invoke-DevGroup([string]$Key, [ValidateSet('start', 'stop')][string]$Action) {
    $g = Get-DevGroups | Where-Object Key -eq $Key
    if (-not $g) { throw "Unknown group '$Key'" }
    $members = @($g.Members | ForEach-Object { Get-DevProject $_ })
    if ($Action -eq 'stop') { [array]::Reverse($members) }
    foreach ($m in $members) {
        $running = (Get-DevStatus $m).Running
        if ($Action -eq 'stop') { if ($running) { Stop-DevProject $m } ; continue }
        if ($running) { "$($m.Label) draait al."; continue }
        Start-DevProject $m
        if ($m.Ports.Count) {
            $until = (Get-Date).AddSeconds(90)
            while ((Get-Date) -lt $until -and -not (Test-DevPort $m.Ports[0])) { Start-Sleep -Milliseconds 1000 }
        }
    }
}

# Health check for projects that are up and have a URL: all GETs in parallel, 3 s in total.
# 5xx or no answer turns the status partial; Http holds the code (0 = no answer). Local certificates are accepted.
function Add-DevHealth($Projects, [hashtable]$Statuses) {
    $todo = @($Projects | Where-Object { $Statuses[$_.Key].State -eq 'up' -and $_.Url -match '^https?://' })
    if (-not $todo.Count) { return }
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.ServerCertificateCustomValidationCallback = [Net.Http.HttpClientHandler]::DangerousAcceptAnyServerCertificateValidator
    $client = [Net.Http.HttpClient]::new($handler); $client.Timeout = [TimeSpan]::FromSeconds(3)
    try {
        $tasks = @{}; foreach ($p in $todo) { $tasks[$p.Key] = $client.GetAsync($p.Url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead) }
        try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($tasks.Values), 3500) } catch { }   # faulted tasks: no answer
        foreach ($p in $todo) {
            $t = $tasks[$p.Key]; $s = $Statuses[$p.Key]
            $s.Http = if ($t.Status -eq 'RanToCompletion') { [int]$t.Result.StatusCode } else { 0 }
            $s.Detail = (@($s.Detail, $(if ($s.Http) { "HTTP $($s.Http)" } else { 'HTTP geen antwoord' })) | Where-Object { $_ }) -join ', '
            if ($s.Http -eq 0 -or $s.Http -ge 500) { $s.State = 'partial' }
        }
    } finally { $client.Dispose() }
}

function Remove-DevAnsi([string]$Text) { $Text -replace "\x1b\[[0-9;?]*[A-Za-z]", '' }

# Last lines of a project log (shared read, ANSI codes stripped).
function Get-DevLogTail([string]$Key, [int]$Count = 20) {
    $f = Get-DevLogPath $Key
    if (-not (Test-Path $f)) { return @() }
    try {
        $fs = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite, Delete')
        try {
            $len = [Math]::Min($fs.Length, 16KB); [void]$fs.Seek(-$len, 'End')
            $buf = [byte[]]::new($len); [void]$fs.Read($buf, 0, $len)
        } finally { $fs.Dispose() }
        @((Remove-DevAnsi ([Text.Encoding]::UTF8.GetString($buf))) -split "\r?\n" | Where-Object { $_.Trim() } | Select-Object -Last $Count)
    } catch { @() }
}

# Containers and disk use per engine (Docker Desktop and the WSL docker). Read-only.
function Get-DevDockerOverview {
    foreach ($eng in @(@{ Id = 'win'; Name = 'Docker Desktop' }, @{ Id = 'wsl'; Name = "WSL ($($script:Distro))" })) {
        $run = { param($dArgs) if ($eng.Id -eq 'win') { & docker.exe @dArgs 2>$null } else { & wsl.exe -d $script:Distro -- docker @dArgs 2>$null } }
        $ps = & $run @('ps', '-a', '--size', '--format', '{{json .}}')
        if ($LASTEXITCODE -ne 0) { @{ Id = $eng.Id; Name = $eng.Name; Up = $false; Containers = @(); Df = @() }; continue }
        $df = & $run @('system', 'df', '--format', '{{json .}}')
        @{ Id = $eng.Id; Name = $eng.Name; Up = $true
           Containers = @($ps | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json })
           Df = @($df | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json }) }
    }
}

# Removes stopped containers only (never volumes or images).
function Invoke-DevDockerPrune([ValidateSet('win', 'wsl')][string]$Engine) {
    $out = if ($Engine -eq 'win') { & docker.exe container prune -f 2>&1 } else { & wsl.exe -d $script:Distro -- docker container prune -f 2>&1 }
    @($out | ForEach-Object { "$_" })
}

# Startup-folder shortcut that starts the exe hidden in the tray.
function Get-DevStartupLink { Join-Path $(if ($env:DEVMENU_STARTUP) { $env:DEVMENU_STARTUP } else { [Environment]::GetFolderPath('Startup') }) 'Devmenu.lnk' }

function Set-DevAutostart([bool]$On) {
    $lnk = Get-DevStartupLink
    if (-not $On) { Remove-Item $lnk -ErrorAction SilentlyContinue; return }
    if (-not $env:DEVMENU_EXE) { return }   # running from source: nothing to start
    $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
    $sc.TargetPath = $env:DEVMENU_EXE; $sc.Arguments = 'tray'; $sc.WorkingDirectory = Split-Path $env:DEVMENU_EXE
    $sc.Description = 'Devmenu in het systeemvak'; $sc.Save()
}

# Adds a project to a group or removes it (keeping the start order of the others) and saves. Returns validation errors.
function Set-DevProjectGroup([string]$Key, [string]$Group, [bool]$Member) {
    $groups = @(foreach ($g in @(Get-DevGroups)) {
        $m = @($g.Members)
        if ($g.Key -eq $Group) {
            if (-not $Member) { $m = @($m | Where-Object { $_ -ne $Key }) } elseif ($Key -notin $m) { $m += $Key }
        }
        @{ Key = $g.Key; Label = $g.Label; Members = $m } })
    Save-DevProjects (Get-DevProjects) $script:ConfigPath $groups
}

# ======================= updates =======================
# Releases of the public repo; DEVMENU_UPDATE_URL points elsewhere for tests and forks.
$script:UpdateUrl = if ($env:DEVMENU_UPDATE_URL) { $env:DEVMENU_UPDATE_URL } else { 'https://api.github.com/repos/BarryPooter/devmenu/releases/latest' }

# A newer release than the running exe: @{ Version; Url; Digest }, else $null. Only when started from the exe.
function Get-DevUpdate {
    if (-not ($env:DEVMENU_EXE -and $env:DEVMENU_VERSION)) { return $null }
    $rel = Invoke-RestMethod $script:UpdateUrl -Headers @{ 'User-Agent' = 'devmenu'; Accept = 'application/vnd.github+json' } -TimeoutSec 15
    $asset = $rel.assets | Where-Object name -eq 'devmenu.exe' | Select-Object -First 1
    if (-not $asset -or [version]$rel.tag_name -le [version]$env:DEVMENU_VERSION) { return $null }
    @{ Version = "$($rel.tag_name)"; Url = $asset.browser_download_url; Digest = "$($asset.digest)" }
}

# Downloads next to the exe, checks digest and version, then swaps: exe -> .old, .new -> exe. The old exe stays on any error.
function Install-DevUpdate($Update, [string]$Exe = $env:DEVMENU_EXE) {
    $new = "$Exe.new"; $old = "$Exe.old"
    try {
        Invoke-WebRequest $Update.Url -OutFile $new -Headers @{ 'User-Agent' = 'devmenu' } -TimeoutSec 120
        if ($Update.Digest -match '^sha256:([0-9a-fA-F]{64})$' -and (Get-FileHash $new -Algorithm SHA256).Hash -ne $Matches[1]) { throw 'het controlegetal klopt niet' }
        $ver = [Diagnostics.FileVersionInfo]::GetVersionInfo($new).ProductVersion
        if ($ver -ne $Update.Version) { throw "het bestand heeft versie '$ver'" }
    } catch { Remove-Item $new -ErrorAction SilentlyContinue; throw "Update naar $($Update.Version) mislukt: $($_.Exception.Message)" }
    Remove-Item $old -ErrorAction SilentlyContinue
    Move-Item $Exe $old
    try { Move-Item $new $Exe } catch { Move-Item $old $Exe; throw "Update naar $($Update.Version) mislukt: $($_.Exception.Message)" }
}

# Starts the (new) exe a few seconds from now, after this process has quit and closed its window.
# Ends this devmenu process at once, whatever still runs in the background (runspaces, timers, windows). Removes
# the tray icon first, so no ghost icon stays behind. Started projects are separate processes and keep running.
function Stop-DevSelf {
    try { Remove-DevTray } catch {}
    [Environment]::Exit(0)
}

function Start-DevExeDelayed([string]$Exe = $env:DEVMENU_EXE) {
    Start-Process cmd.exe -ArgumentList '/d', '/c', "ping -n 4 127.0.0.1 >nul & start `"`" `"$Exe`" gui" -WindowStyle Hidden
}

function Invoke-DevAction([string]$Key, [string]$Action) {
    $p = Get-DevProject $Key
    switch ($Action) {
        'start'  { Start-DevProject $p }
        'stop'   { Stop-DevProject $p }
        'status' { $s = Get-DevStatus $p; "$($p.Label): $($s.State) ($($s.Detail))" }
        'logs'   { $l = Get-DevLogPath $Key; if (Test-Path $l) { Get-Content $l -Tail 80 } else { 'Nog geen log.' } }
        'fetch'  { Invoke-DevGitSync $p 'fetch' }
        'pull'   { Invoke-DevGitSync $p 'pull' }
        'clean'  { Invoke-DevClean $p }
        default  { throw "Unknown action '$Action' (start|stop|status|logs|fetch|pull|clean)" }
    }
}
