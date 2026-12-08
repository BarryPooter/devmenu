# Docker overview dialog: containers and disk use per engine, and removing stopped containers.
# Dot-sourced by devmenu.ps1 after devgui.ps1; uses its Km* helpers. Never touches volumes or images.

function Format-DevDockerText($Overview) {
    $out = [Collections.Generic.List[string]]::new()
    $cut = { param($s, $n) $s = "$s"; if ($s.Length -gt $n) { $s.Substring(0, $n - 1) + [char]0x2026 } else { $s.PadRight($n) } }
    foreach ($e in $Overview) {
        if (-not $e.Up) { $out.Add("$($e.Name): niet actief"); $out.Add(''); continue }
        $run = @($e.Containers | Where-Object State -eq 'running').Count
        $out.Add("$($e.Name): $($e.Containers.Count) container(s), $run actief, $($e.Containers.Count - $run) gestopt")
        if ($e.Containers.Count) {
            $out.Add('  ' + (& $cut 'NAAM' 34) + ' ' + (& $cut 'IMAGE' 34) + ' ' + (& $cut 'STATUS' 24) + ' GROOTTE')
            foreach ($c in $e.Containers | Sort-Object { $_.State -ne 'running' }, Names) {
                $out.Add('  ' + (& $cut $c.Names 34) + ' ' + (& $cut $c.Image 34) + ' ' + (& $cut $c.Status 24) + ' ' + ($c.Size -replace '\s*\(virtual.*', ''))
            }
        }
        if ($e.Df.Count) {
            $out.Add('  Schijfgebruik:')
            foreach ($d in $e.Df) { $out.Add('    ' + (& $cut $d.Type 16) + ' ' + (& $cut $d.Size 10) + " vrij te maken: $($d.Reclaimable)") }
        }
        $out.Add('')
    }
    $out -join "`r`n"
}

function Show-DevDockerOverview($owner) {
    $sz = { param($n) [int]($n * $script:Zoom) }
    $dv = @{ Data = $null; Job = $null; Handle = $null }
    $dlg = [Windows.Forms.Form]@{ FormBorderStyle = 'None'; StartPosition = 'CenterParent'; ShowInTaskbar = $false; KeyPreview = $true
                                  Width = (& $sz 1000); Height = (& $sz 600); Font = (Get-KmFont 9) }
    Set-DoubleBuffer $dlg
    Register-KmColor $dlg 'BackColor' 'surface'
    $dlg.Add_Paint({ $pen = [Drawing.Pen]::new($script:Pal['border']); $_.Graphics.DrawRectangle($pen, 0, 0, $dlg.Width - 1, $dlg.Height - 1); $pen.Dispose() })
    $dlg.Add_MouseDown({ if ($_.Button -eq 'Left') { [void][DevWin]::ReleaseCapture(); [void][DevWin]::SendMessage($dlg.Handle, 0xA1, 2, 0) } })
    $dlg.Add_KeyDown({ if ($_.KeyCode -eq 'Escape') { $dlg.Close() } })

    $pad = & $sz 24
    $dlg.Controls.Add((New-KmLabel 'Docker-overzicht' $pad (& $sz 18) 13 'text' 'Bold'))
    $dlg.Controls.Add((New-KmLabel 'Containers van Docker Desktop en de docker in WSL. Opruimen haalt alleen gestopte containers weg: volumes, images en databases blijven staan.' ($pad + 2) (& $sz 48) 8.5 'text-muted'))
    $close = New-KmButton '' ([string][char]0xE711) 'icon' { $dlg.Close() } 'Sluiten (Esc)'
    $close.Location = [Drawing.Point]::new($dlg.Width - $close.Width - (& $sz 14), (& $sz 14)); $dlg.Controls.Add($close)

    $box = [Windows.Forms.TextBox]@{ Multiline = $true; ReadOnly = $true; ScrollBars = 'Vertical'; WordWrap = $false; BorderStyle = 'None'; Font = (Get-KmFont 8.5 -Mono)
                                     Location = [Drawing.Point]::new($pad, (& $sz 84)); Size = [Drawing.Size]::new($dlg.Width - 2 * $pad, $dlg.Height - (& $sz 160)); Text = 'Bezig met ophalen...' }
    Register-KmColor $box 'BackColor' 'bg'; Register-KmColor $box 'ForeColor' 'text'
    $dlg.Controls.Add($box)

    $btnY = $dlg.Height - (& $sz 58)
    $load = {
        if ($dv.Handle) { return }
        $box.Text = 'Bezig met ophalen...'; $prune.Enabled = $false
        $ps = [PowerShell]::Create()
        [void]$ps.AddScript({ param($lib) . $lib; @(Get-DevDockerOverview) }).AddArgument((Join-Path $script:DevRoot 'devlib.ps1'))
        $dv.Job = $ps; $dv.Handle = $ps.BeginInvoke(); $timer.Start()
    }
    $refresh = New-KmButton 'Vernieuwen' ([string][char]0xE72C) 'secondary' { & $load } 'Opnieuw ophalen'
    $prune = New-KmButton 'Gestopte containers opruimen' ([string][char]0xE74D) 'danger' {
        $stopped = @(foreach ($e in $dv.Data) { if ($e.Up) { @{ Id = $e.Id; Name = $e.Name; Count = @($e.Containers | Where-Object State -ne 'running').Count } } }) | Where-Object { $_.Count }
        if (-not $stopped) { [void][Windows.Forms.MessageBox]::Show($dlg, 'Er zijn geen gestopte containers.', 'Docker-overzicht'); return }
        $list = ($stopped | ForEach-Object { "  $($_.Name): $($_.Count) container(s)" }) -join "`n"
        $text = "Gestopte containers verwijderen?`n`n$list`n`nVolumes, images en databases blijven staan. Gestopte DDEV-containers maakt 'ddev start' opnieuw aan."
        if ([Windows.Forms.MessageBox]::Show($dlg, $text, 'Containers opruimen', 'YesNo', 'Question', 'Button2') -ne 'Yes') { return }
        $dlg.Cursor = 'WaitCursor'
        try { foreach ($s in $stopped) { [void](Invoke-DevDockerPrune $s.Id) } } finally { $dlg.Cursor = 'Default' }
        & $load
    } 'Alleen containers die niet draaien (docker container prune)'
    $refresh.Location = [Drawing.Point]::new($pad, $btnY)
    $prune.Location = [Drawing.Point]::new($dlg.Width - $pad - $prune.Width, $btnY)
    $dlg.Controls.AddRange(@($refresh, $prune))

    $timer = [Windows.Forms.Timer]@{ Interval = 200 }
    $timer.Add_Tick({
        if (-not ($dv.Handle -and $dv.Handle.IsCompleted)) { return }
        $timer.Stop()
        try { $dv.Data = @($dv.Job.EndInvoke($dv.Handle)); $box.Text = Format-DevDockerText $dv.Data } catch { $box.Text = "Ophalen mislukt: $($_.Exception.Message)" }
        $dv.Job.Dispose(); $dv.Job = $null; $dv.Handle = $null
        $prune.Enabled = [bool]($dv.Data | Where-Object Up)
    })
    $dlg.Add_Shown({ $pref = 2; [void][DevWin]::DwmSetWindowAttribute($dlg.Handle, 33, [ref]$pref, 4); & $load })
    [void]$dlg.ShowDialog($owner)
    $timer.Stop(); $timer.Dispose(); if ($dv.Job) { $dv.Job.Dispose() }
    $dlg.Dispose()
}
