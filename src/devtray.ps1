# System tray icon and notifications for the devmenu popup.
# Dot-sourced by devmenu.ps1 after devgui.ps1. The icon outlives the popup window: it is created once and
# survives rebuilds (text size, saved projects). Menu handlers run inside the popup's message loop, so they
# reach the current window through $script:Gui (set by Show-DevGuiOnce).

function New-DevTrayIcon {
    # Rounded square in the theme accent with a "D".
    $bmp = [Drawing.Bitmap]::new(32, 32)
    $g = [Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
    $path = New-RoundPath 1 1 30 30 9
    $b = [Drawing.SolidBrush]::new($script:Pal['accent']); $g.FillPath($b, $path); $b.Dispose(); $path.Dispose()
    $sf = [Drawing.StringFormat]::new(); $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $f = [Drawing.Font]::new($script:FontName, 17, [Drawing.FontStyle]::Bold, [Drawing.GraphicsUnit]::Pixel)
    $tb = [Drawing.SolidBrush]::new($script:Pal['on-accent']); $g.DrawString('D', $f, $tb, [Drawing.RectangleF]::new(0, 1, 32, 32), $sf)
    $tb.Dispose(); $f.Dispose(); $sf.Dispose(); $g.Dispose()
    $icon = [Drawing.Icon]::FromHandle($bmp.GetHicon())
    $bmp.Dispose()
    $icon
}

function Initialize-DevTray {
    if ($script:Tray) { return }
    $menu = [Windows.Forms.ContextMenuStrip]@{ ShowImageMargin = $false }
    $script:Tray = [Windows.Forms.NotifyIcon]@{ Icon = (New-DevTrayIcon); Text = 'Devmenu'; Visible = $true; ContextMenuStrip = $menu }
    $script:Tray.Tag = @{ LastKey = $null }
    $script:Tray.Add_MouseClick({ if ($_.Button -eq 'Left' -and $script:Gui) { & $script:Gui.Show } })
    $script:Tray.Add_BalloonTipClicked({ if ($script:Gui) { & $script:Gui.Show $script:Tray.Tag.LastKey } })
    # The menu is rebuilt on every open, so it always shows the current status and groups.
    $menu.Add_Opening({
        $m = $this; $m.Items.Clear(); $gui = $script:Gui
        if (-not $gui) { $_.Cancel = $true; return }
        $item = { param($text, $tag, [scriptblock]$do, [bool]$checked = $false)
            $it = [Windows.Forms.ToolStripMenuItem]::new($text); $it.Tag = @{ Arg = $tag; Do = $do }; $it.Checked = $checked
            $it.Add_Click({ & $this.Tag.Do $this.Tag.Arg }); [void]$m.Items.Add($it); $it }
        $open = & $item 'Openen' $null { & $script:Gui.Show }; $open.Font = [Drawing.Font]::new($open.Font, [Drawing.FontStyle]::Bold)
        [void]$m.Items.Add('-')
        foreach ($p in $gui.Projects) {
            $s = $gui.State.Status[$p.Key]
            [void](& $item $p.Label $p.Key { param($k) & $script:Gui.Toggle $k } ([bool]($s -and $s.Running)))
        }
        $groups = @(Get-DevGroups)
        if ($groups.Count) {
            [void]$m.Items.Add('-')
            foreach ($g in $groups) {
                $up = & $gui.GroupUp $g
                [void](& $item "Groep $($g.Label): $(if ($up) { 'stoppen' } else { 'starten' })" $g { param($grp) & $script:Gui.Group $grp })
            }
        }
        [void]$m.Items.Add('-')
        [void](& $item 'Notities...' $null { Show-DevNotes })
        [void](& $item 'SSH-servers...' $null { & $script:Gui.Ssh })
        $auto = & $item 'Met Windows opstarten' $null { & $script:Gui.Autostart } (Test-Path (Get-DevStartupLink))
        $auto.Enabled = [bool]$env:DEVMENU_EXE
        if (-not $env:DEVMENU_EXE) { $auto.ToolTipText = 'Alleen beschikbaar vanuit devmenu.exe' }
        [void](& $item 'Afsluiten' $null { & $script:Gui.Quit })
        $force = & $item 'Geforceerd afsluiten' $null { Stop-DevSelf }
        $force.ToolTipText = 'Stopt het devmenu direct, ook als er nog iets op de achtergrond loopt. Je projecten blijven draaien.'
        $_.Cancel = $false
    })
}

function Remove-DevTray {
    if (-not $script:Tray) { return }
    $script:Tray.Visible = $false; $script:Tray.Dispose(); $script:Tray = $null
}

# Tray tooltip, max 63 characters.
function Update-DevTrayText([int]$Running) {
    if (-not $script:Tray) { return }
    $script:Tray.Text = 'Devmenu' + $(if ($Running -eq 1) { ' - 1 project draait' } elseif ($Running) { " - $Running projecten draaien" })
}

function Show-DevNotice([string]$Key, [string]$Title, [string]$Text, [string]$Icon = 'Warning') {
    if ($null -ne $script:NoticeLog) { $script:NoticeLog.Add("$Key|$Title|$Text") }   # tests
    if (-not $script:Tray) { return }
    $script:Tray.Tag.LastKey = $Key
    $script:Tray.ShowBalloonTip(10000, $Title, $(if ($Text) { $Text } else { ' ' }), $Icon)
}

# Most telling log line: the last error-like line, else the last line.
function Get-DevLogHint([string]$Key) {
    $lines = @(Get-DevLogTail $Key 40 | Where-Object { $_ -notmatch '^\[devmenu ' })
    $line = $lines | Where-Object { $_ -match 'error|fout|fail|exception|EADDRINUSE|denied' } | Select-Object -Last 1
    if (-not $line) { $line = $lines | Select-Object -Last 1 }
    $line = "$line".Trim()
    if ($line.Length -gt 180) { $line.Substring(0, 177) + '...' } else { $line }
}

# Compares the new status with the previous one: crash (stopped without a stop from us) and a start that
# still is not up after 60 s. $State.StartedAt holds the start clicks (Pending is cleared as soon as the
# project runs, but the hang check must also cover "runs but never comes up"); $State.Pending marks user stops.
function Update-DevAlerts($State, $P, $Old, $New) {
    $k = $P.Key
    $userStop = $State.Pending[$k] -and $State.Pending[$k].WasRunning
    # A stop always removes the run file, so it still being there means the processes died by themselves.
    if ($Old -and $Old.Running -and -not $New.Running -and -not $userStop -and (Test-Path (Get-DevRunPath $k))) {
        $State.StartedAt.Remove($k)
        Show-DevNotice $k "$($P.Label) is gestopt" (Get-DevLogHint $k)
    }
    $t = $State.StartedAt[$k]
    if ($t -and ((Get-Date) - $t).TotalSeconds -ge 60) {
        $State.StartedAt.Remove($k)
        if ($New.State -ne 'up') {
            $what = if ($P.Ports.Count) { "luistert na 60 s nog niet op :$($P.Ports[0])" } else { 'is na 60 s nog niet bereikbaar' }
            Show-DevNotice $k "$($P.Label) $what" ((@($New.Detail, (Get-DevLogHint $k)) | Where-Object { $_ }) -join "`n")
        }
    }
}
