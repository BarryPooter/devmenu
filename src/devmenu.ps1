<#
.SYNOPSIS
  Devmenu: start, stop and open local dev environments.
.EXAMPLE
  devmenu                     # terminal menu
  devmenu gui                 # popup window (stays in the system tray)
  devmenu gui tray            # start hidden in the system tray
  devmenu group:<key> start   # start a group in order (stop: reverse)
  devmenu status              # status of all projects
  devmenu kmservice start     # direct action (start|stop|status|logs)
#>
param([string]$Arg1, [string]$Arg2)

. (Join-Path $PSScriptRoot 'devlib.ps1')
. (Join-Path $PSScriptRoot 'devssh.ps1')
. (Join-Path $PSScriptRoot 'devsites.ps1')
. (Join-Path $PSScriptRoot 'devphp.ps1')

# Runs `devmenu.ps1 <key> <action>` in its own pwsh process, so the menu stays responsive.
function Invoke-Launcher([string]$Key, [string]$Action, [switch]$Background) {
    if ($Background) {
        Start-Process pwsh -ArgumentList '-NoProfile', '-NonInteractive', '-File', $PSCommandPath, $Key, $Action -WindowStyle Hidden | Out-Null
    } else {
        & pwsh -NoProfile -NonInteractive -File $PSCommandPath $Key $Action
    }
}

function Open-DevUrl([string]$Url) { Start-Process $Url | Out-Null }

$SshSync    = Join-Path $PSScriptRoot 'ssh-sync\Sync-SshHosts.ps1'
$SshSyncLog = Join-Path $script:StateDir 'ssh-sync.log'
function Get-SshSyncLast { if (Test-Path $SshSyncLog) { (Get-Content $SshSyncLog -Tail 1) } else { 'Nog niet gesynct.' } }

# ======================= terminal menu =======================

# Ports of $P taken by another project (or an unknown process): ask first, stop those projects/processes and wait until
# the ports are free. $true = start $P.
function Confirm-DevCliPortConflict($P) {
    $f = Format-DevPortConflict $P (Find-DevPortConflicts $P)
    if (-not $f) { return $true }
    Write-Host "`n$($f.Text)" -ForegroundColor Yellow
    $a = Read-Host "[j] $($f.Choice)  [n] Annuleren"
    if ($a -notin 'j', 'ja', 'y') { Write-Host 'Geannuleerd.'; return $false }
    foreach ($q in $f.Stop) { Invoke-Launcher $q.Key stop | Out-Host }
    try { Stop-DevPortOwners $f.Kill } catch { Write-Host "Stoppen mislukt: $($_.Exception.Message) $($P.Label) is niet gestart." -ForegroundColor Red; return $false }
    if ($f.Ports.Count) {
        Write-Host "Wachten tot poort $(Join-DevNl $f.Ports) vrij is..."
        if (-not (Wait-DevPortsFree $f.Ports 60)) {
            Write-Host "Poort $(Join-DevNl $f.Ports) is na 60 seconden nog in gebruik. $($P.Label) is niet gestart." -ForegroundColor Red
            return $false
        }
    }
    $true
}

function Show-DevCli {
    $projects = @(Get-DevProjects)
    $icon = @{ up = '[*]'; partial = '[~]'; down = '[ ]' }
    $color = @{ up = 'Green'; partial = 'Yellow'; down = 'DarkGray' }
    while ($true) {
        Clear-Host
        Write-Host 'Devmenu' -ForegroundColor Cyan
        $docker = Get-DevDockerSnapshot
        for ($i = 0; $i -lt $projects.Count; $i++) {
            $p = $projects[$i]; $s = Get-DevStatus $p $docker
            Write-Host ("{0,2}. {1} " -f ($i + 1), $icon[$s.State]) -NoNewline -ForegroundColor $color[$s.State]
            Write-Host ("{0,-24} {1,-34} {2}" -f $p.Label, $p.Url, $s.Detail)
        }
        Write-Host "`nSSH-servers: $(Get-SshSyncLast)" -ForegroundColor DarkGray
        $sel = Read-Host "Kies een nummer (s = SSH-servers syncen, q = stoppen, enter = verversen)"
        if ($sel -eq 'q') { return }
        if ($sel -eq 's') { & pwsh -NoProfile -File $SshSync -Distro $script:Distro; Read-Host "`nenter = terug" | Out-Null; continue }
        if (-not ($sel -as [int]) -or [int]$sel -lt 1 -or [int]$sel -gt $projects.Count) { continue }
        $p = $projects[[int]$sel - 1]
        Write-Host "`n$($p.Label) - $($p.Desc)" -ForegroundColor Cyan
        Write-Host "Map: $($p.Dir)   Start: $($p.Start -join ' ; ')"
        $links = @($p.Links.GetEnumerator() | Sort-Object Name)
        $a = Read-Host '[s]tart  s[t]op  [o]pen  [l]og  [k]links  (enter = terug)'
        switch ($a) {
            's' { if (Confirm-DevCliPortConflict $p) { Invoke-Launcher $p.Key start } }
            't' { Invoke-Launcher $p.Key stop }
            'o' { Open-DevUrl $p.Url }
            'l' { Invoke-Launcher $p.Key logs }
            'k' {
                for ($j = 0; $j -lt $links.Count; $j++) { Write-Host (" {0}. {1,-10} {2}" -f ($j + 1), $links[$j].Name, $links[$j].Value) }
                $l = Read-Host 'Welke link'
                if ($l -as [int] -and [int]$l -ge 1 -and [int]$l -le $links.Count) { Open-DevUrl $links[[int]$l - 1].Value }
            }
        }
        if ($a -in 's', 't', 'l') { Read-Host "`nenter = terug" | Out-Null }
    }
}

# ======================= popup window =======================

. (Join-Path $PSScriptRoot 'devgui.ps1')
. (Join-Path $PSScriptRoot 'deveditor.ps1')
. (Join-Path $PSScriptRoot 'devtray.ps1')
. (Join-Path $PSScriptRoot 'devdocker.ps1')
. (Join-Path $PSScriptRoot 'devnotes.ps1')

# ======================= entry =======================

switch ($Arg1) {
    ''       { Show-DevCli }
    'gui'    { Show-DevGui -Tray:($Arg2 -eq 'tray') }
    'status' {
        $d = Get-DevDockerSnapshot; $all = @{}
        foreach ($p in Get-DevProjects) { $all[$p.Key] = Get-DevStatus $p $d }
        Add-DevHealth (Get-DevProjects) $all
        foreach ($p in Get-DevProjects) { $s = $all[$p.Key]; '{0,-16} {1,-8} {2}' -f $p.Key, $s.State, $s.Detail }
    }
    { $_ -like 'group:*' } { Invoke-DevGroup $Arg1.Substring(6) $Arg2 }
    default  { Invoke-DevAction -Key $Arg1 -Action $(if ($Arg2) { $Arg2 } else { 'status' }) }
}
