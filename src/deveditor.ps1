# Project editor for the devmenu popup: edit projects.psd1 in a themed dialog.
# Dot-sourced by devmenu.ps1 after devgui.ps1; uses its Km* helpers and $script:Pal.

# Borderless text box inside a rounded, themed frame. Returns the TextBox; add $tb.Parent to the form.
function New-KmTextField([int]$x, [int]$y, [int]$w, [int]$h, [switch]$Multi) {
    $z = $script:Zoom
    $frame = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new($x, $y); Size = [Drawing.Size]::new($w, $h); BackColor = [Drawing.Color]::Transparent }
    Set-DoubleBuffer $frame
    $tb = [Windows.Forms.TextBox]@{ BorderStyle = 'None'; Multiline = [bool]$Multi; AcceptsReturn = [bool]$Multi; WordWrap = $false; Font = (Get-KmFont 9) }
    $tb.Width = $w - [int](22 * $z)
    if ($Multi) { $tb.Location = [Drawing.Point]::new([int](11 * $z), [int](8 * $z)); $tb.Height = $h - [int](16 * $z); $tb.ScrollBars = 'None' }
    else { $tb.Location = [Drawing.Point]::new([int](11 * $z), [int](($h - $tb.PreferredHeight) / 2) + 1) }
    Register-KmColor $tb 'BackColor' 'bg'; Register-KmColor $tb 'ForeColor' 'text'
    $frame.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'; $tb = $this.Controls[0]
        $path = New-RoundPath 0.5 0.5 ($this.Width - 1.5) ($this.Height - 1.5) (10 * $script:Zoom)
        $br = [Drawing.SolidBrush]::new($tb.BackColor); $g.FillPath($br, $path); $br.Dispose()
        $col = if ($tb.Focused -and -not $tb.ReadOnly) { $P['accent'] } else { $P['border'] }
        $pen = [Drawing.Pen]::new($col, $(if ($tb.Focused -and -not $tb.ReadOnly) { 2 } else { 1 })); $g.DrawPath($pen, $path); $pen.Dispose(); $path.Dispose()
    })
    $frame.Add_Click({ $this.Controls[0].Focus() })
    $tb.Add_GotFocus({ $this.Parent.Invalidate() })
    $tb.Add_LostFocus({ $this.Parent.Invalidate() })
    $frame.Controls.Add($tb)
    $tb
}

# Returns $true when the project list was saved. $running: key -> $true for projects that run now.
function Show-DevProjectEditor($owner, [hashtable]$running = @{}) {
    $sz = { param($n) [int]($n * $script:Zoom) }
    $copy = { param($p) $c = $p.Clone(); $c.Links = $p.Links.Clone(); $c.Start = @($p.Start); $c.Ports = @($p.Ports); $c.Orig = $p.Key; $c }
    $ed = @{ List = [Collections.ArrayList]@(Get-DevProjects | ForEach-Object { & $copy $_ }); Sel = 0; Dirty = $false; Loading = $false; Saved = $false }

    $dlg = [Windows.Forms.Form]@{ FormBorderStyle = 'None'; StartPosition = 'CenterParent'; ShowInTaskbar = $false; KeyPreview = $true
                                  Width = (& $sz 1050); Height = (& $sz 690); Font = (Get-KmFont 9) }
    Set-DoubleBuffer $dlg
    Register-KmColor $dlg 'BackColor' 'surface'
    $dlg.Add_Shown({ $pref = 2; [void][DevWin]::DwmSetWindowAttribute($dlg.Handle, 33, [ref]$pref, 4) })
    $dlg.Add_Paint({ $pen = [Drawing.Pen]::new($script:Pal['border']); $_.Graphics.DrawRectangle($pen, 0, 0, $dlg.Width - 1, $dlg.Height - 1); $pen.Dispose() })
    $dlg.Add_MouseDown({ if ($_.Button -eq 'Left') { [void][DevWin]::ReleaseCapture(); [void][DevWin]::SendMessage($dlg.Handle, 0xA1, 2, 0) } })
    $cancel = {
        if ($ed.Dirty -and [Windows.Forms.MessageBox]::Show($dlg, 'Je wijzigingen zijn nog niet opgeslagen. Toch sluiten?', 'Projecten bewerken', 'YesNo', 'Question') -ne 'Yes') { return }
        $dlg.Close()
    }
    $dlg.Add_KeyDown({ if ($_.KeyCode -eq 'Escape') { & $cancel } })

    $pad = & $sz 24
    $dlg.Controls.Add((New-KmLabel 'Projecten bewerken' $pad (& $sz 18) 13 'text' 'Bold'))
    $dlg.Controls.Add((New-KmLabel 'Wijzigingen gaan pas in na Opslaan. De volgorde bepaalt de toetsen 1-9.' ($pad + 2) (& $sz 48) 8.5 'text-muted'))
    $close = New-KmButton '' ([string][char]0xE711) 'icon' { & $cancel } 'Sluiten (Esc)'
    $close.Location = [Drawing.Point]::new($dlg.Width - $close.Width - (& $sz 14), (& $sz 14)); $dlg.Controls.Add($close)

    # ---------------- left: project list ----------------
    $rowH = & $sz 44; $listW = & $sz 300; $listTop = & $sz 90; $listH = & $sz 500
    $scroll = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new($pad, $listTop); Size = [Drawing.Size]::new($listW, $listH); AutoScroll = $true; BackColor = [Drawing.Color]::Transparent }
    $list = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new(0, 0); Width = $listW - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth; BackColor = [Drawing.Color]::Transparent; Cursor = 'Hand' }
    Set-DoubleBuffer $list
    $list.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'; $z = $script:Zoom
        for ($i = 0; $i -lt $ed.List.Count; $i++) {
            $proj = $ed.List[$i]; $y = $i * $rowH
            if ($i -eq $ed.Sel) {
                $pp = New-RoundPath 1 ($y + 2) ($this.Width - 3) ($rowH - 4) (10 * $z)
                $br = [Drawing.SolidBrush]::new($P['accent-soft']); $g.FillPath($br, $pp); $br.Dispose(); $pp.Dispose()
            }
            $sb = [Drawing.SolidBrush]::new($P.Chart[$i % 8]); $g.FillRectangle($sb, 8 * $z, $y + 10 * $z, 4 * $z, $rowH - 20 * $z); $sb.Dispose()
            $num = if ($i -lt 9) { "$($i + 1)  " } else { '' }
            $label = if ($proj.Label) { $proj.Label } else { '(nieuw project)' }
            $tb = [Drawing.SolidBrush]::new($P['text']); $mb = [Drawing.SolidBrush]::new($P['text-muted'])
            $g.DrawString("$num$label", (Get-KmFont 9 'Bold'), $tb, [Drawing.RectangleF]::new(20 * $z, $y + 5 * $z, $this.Width - 26 * $z, 18 * $z))
            $g.DrawString("$($proj.Key) $([char]0xB7) $($proj.Host)$(if ($running[$proj.Orig]) { " $([char]0xB7) draait" })", (Get-KmFont 7.5), $mb, 21 * $z, $y + 24 * $z)
            $tb.Dispose(); $mb.Dispose()
        }
    })
    $list.Add_MouseClick({ $i = [Math]::Floor($_.Y / $rowH); if ($i -lt $ed.List.Count) { & $select $i } })
    $scroll.Controls.Add($list); $dlg.Controls.Add($scroll)

    $btnY = $listTop + $listH + (& $sz 10)
    $move = { param($d) $i = $ed.Sel; $j = $i + $d; if ($j -lt 0 -or $j -ge $ed.List.Count) { return }
              $item = $ed.List[$i]; $ed.List.RemoveAt($i); $ed.List.Insert($j, $item); $ed.Dirty = $true; & $select $j }
    $up = New-KmButton '' ([string][char]0xE70E) 'icon' { & $move -1 } 'Omhoog'
    $down = New-KmButton '' ([string][char]0xE70D) 'icon' { & $move 1 } 'Omlaag'
    $new = New-KmButton 'Nieuw' ([string][char]0xE710) 'secondary' {
        [void]$ed.List.Add(@{ Key = ''; Label = ''; Host = 'win'; Dir = ''; Desc = ''; Start = @('npm run dev'); Stop = ''; Ports = @(); Docker = 'none'; Url = ''; Links = @{}; Orig = $null })
        $ed.Dirty = $true; & $select ($ed.List.Count - 1); $fName.Focus()
    } 'Nieuw project toevoegen'
    $del = New-KmButton 'Verwijderen' ([string][char]0xE74D) 'danger' {
        $p = $ed.List[$ed.Sel]; if (-not $p) { return }
        if ($running[$p.Orig]) { & $showErrors @("$($p.Label) draait nog: stop het project eerst."); return }
        if ([Windows.Forms.MessageBox]::Show($dlg, "'$($p.Label)' uit het devmenu verwijderen? De projectmap blijft staan.", 'Projecten bewerken', 'YesNo', 'Question') -ne 'Yes') { return }
        $ed.List.RemoveAt($ed.Sel); $ed.Dirty = $true; & $select ([Math]::Min($ed.Sel, $ed.List.Count - 1))
    } 'Project uit de lijst halen (de map blijft staan)'
    $up.Location = [Drawing.Point]::new($pad, $btnY); $down.Location = [Drawing.Point]::new($up.Right + (& $sz 4), $btnY)
    $del.Location = [Drawing.Point]::new($pad + $listW - $del.Width, $btnY); $new.Location = [Drawing.Point]::new($del.Left - $new.Width - (& $sz 8), $btnY)
    $dlg.Controls.AddRange(@($up, $down, $new, $del))

    # ---------------- right: form ----------------
    $fx = $pad + $listW + (& $sz 24); $fw = $dlg.Width - $fx - $pad; $half = [int](($fw - (& $sz 12)) / 2); $fx2 = $fx + $half + (& $sz 12); $fh = & $sz 36
    $caption = { param($text, $hint, $x, $y)
        $l = New-KmLabel $text $x $y 8.5 'text' 'Bold'; $dlg.Controls.Add($l)
        if ($hint) { $dlg.Controls.Add((New-KmLabel $hint ($x + $l.PreferredWidth + (& $sz 6)) ($y + 1) 7.5 'text-muted')) }
        $l }
    $formCtls = [Collections.Generic.List[Windows.Forms.Control]]::new()   # disabled when the list is empty
    $field = { param($x, $y, $w, $h = $fh, [switch]$Multi) $tb = New-KmTextField $x ($y + (& $sz 20)) $w $h -Multi:$Multi; $dlg.Controls.Add($tb.Parent); $formCtls.Add($tb.Parent); $tb }
    $dockerKind = { ($ed.List[$ed.Sel].Docker -split ':')[0] }

    $y1 = & $sz 90; $y2 = & $sz 160; $y3 = & $sz 230; $y4 = & $sz 300; $y5 = & $sz 430; $y6 = & $sz 500
    [void](& $caption 'Naam' '' $fx $y1);              $fName = & $field $fx $y1 (& $sz 300)
    [void](& $caption 'Key' 'a-z, 0-9, -' ($fx + (& $sz 312)) $y1); $fKey = & $field ($fx + (& $sz 312)) $y1 (& $sz 190)
    $hostX = $fx + (& $sz 514)
    [void](& $caption 'Host' '' $hostX $y1)
    $segHost = New-KmSegment $hostX ($y1 + (& $sz 20)) ($fx + $fw - $hostX) $fh @(@('win', 'Windows'), @('wsl', 'WSL')) { $ed.List[$ed.Sel].Host } { param($v) & $setField 'Host' $v; & $refreshHost }
    $dlg.Controls.Add($segHost); $formCtls.Add($segHost)
    $dirCap = & $caption 'Map' '' $fx $y2
    $dirHint = New-KmLabel '' ($fx + $dirCap.PreferredWidth + (& $sz 6)) ($y2 + 1) 7.5 'text-muted'; $dlg.Controls.Add($dirHint)
    $browse = New-KmButton 'Bladeren' ([string][char]0xE838) 'secondary' {
        $fb = [Windows.Forms.FolderBrowserDialog]@{ SelectedPath = $fDir.Text; Description = 'Kies de projectmap' }
        if ($fb.ShowDialog($dlg) -eq 'OK') { $fDir.Text = $fb.SelectedPath }
    } 'Map kiezen in Verkenner'
    $fDir = & $field $fx $y2 ($fw - $browse.Width - (& $sz 10))
    $browse.Location = [Drawing.Point]::new($fx + $fw - $browse.Width, $y2 + (& $sz 20)); $dlg.Controls.Add($browse)
    [void](& $caption 'Omschrijving' 'tooltip in de lijst' $fx $y3); $fDesc = & $field $fx $y3 $fw
    [void](& $caption "Startcommando's" 'een per regel' $fx $y4);  $fStart = & $field $fx $y4 $half (& $sz 100) -Multi
    [void](& $caption 'Links' 'naam = url, een per regel' $fx2 $y4); $fLinks = & $field $fx2 $y4 $half (& $sz 100) -Multi
    [void](& $caption 'Stopcommando' 'mag geen data verwijderen' $fx $y5); $fStop = & $field $fx $y5 $half
    [void](& $caption 'Poorten' "komma's, eerste is de hoofdpoort" $fx2 $y5); $fPorts = & $field $fx2 $y5 $half
    [void](& $caption 'URL' 'openknop en rechtsklikmenu' $fx $y6); $fUrl = & $field $fx $y6 $half
    [void](& $caption 'Docker' '' $fx2 $y6)
    $segW = & $sz 230
    $segDocker = New-KmSegment $fx2 ($y6 + (& $sz 20)) $segW $fh @(@('none', 'Geen'), @('compose', 'Compose'), @('ddev', 'DDEV')) {
        & $dockerKind } { param($v) & $setField 'Docker' $(if ($v -eq 'ddev') { 'ddev:' + $(if ($fDdev.Text) { $fDdev.Text } else { $fKey.Text }) } else { $v }); & $refreshDocker }
    $dlg.Controls.Add($segDocker); $formCtls.Add($segDocker)
    $fDdev = New-KmTextField ($fx2 + $segW + (& $sz 10)) ($y6 + (& $sz 20)) ($half - $segW - (& $sz 10)) $fh; $dlg.Controls.Add($fDdev.Parent); $formCtls.Add($fDdev.Parent)
    $script:Tips.SetToolTip($fDdev, 'DDEV-projectnaam'); $script:Tips.SetToolTip($fDdev.Parent, 'DDEV-projectnaam')
    $lockLbl = New-KmLabel '' $fx ($y2 + 1) 7.5 'warning-ink'; $dlg.Controls.Add($lockLbl)

    # ---------------- bottom: errors + save ----------------
    $save = New-KmButton 'Opslaan' ([string][char]0xE74E) 'primary' { & $doSave } 'Opslaan en het devmenu opnieuw opbouwen'
    $cancelBtn = New-KmButton 'Annuleren' '' 'secondary' { & $cancel }
    $save.Location = [Drawing.Point]::new($fx + $fw - $save.Width, $btnY); $cancelBtn.Location = [Drawing.Point]::new($save.Left - $cancelBtn.Width - (& $sz 8), $btnY)
    $errIcon = [Windows.Forms.Label]@{ Text = [string][char]0xE7BA; Font = (Get-KmFont 10 -Icon); AutoSize = $true; BackColor = [Drawing.Color]::Transparent; Visible = $false
                                       Location = [Drawing.Point]::new($fx, $y6 + (& $sz 70)) }
    Register-KmColor $errIcon 'ForeColor' 'danger-ink'
    $errLbl = [Windows.Forms.Label]@{ AutoSize = $false; Font = (Get-KmFont 8); BackColor = [Drawing.Color]::Transparent; UseMnemonic = $false
                                      Location = [Drawing.Point]::new($fx + (& $sz 22), $y6 + (& $sz 70)); Size = [Drawing.Size]::new($cancelBtn.Left - $fx - (& $sz 30), $btnY + $save.Height - $y6 - (& $sz 70)) }
    Register-KmColor $errLbl 'ForeColor' 'danger-ink'
    $dlg.Controls.AddRange(@($save, $cancelBtn, $errIcon, $errLbl))
    $showErrors = { param($errs) $errLbl.Text = (@($errs) | Select-Object -First 4) -join "`n"; if (@($errs).Count -gt 4) { $errLbl.Text += "`n... en nog $(@($errs).Count - 4)" }; $errIcon.Visible = [bool]$errLbl.Text }

    # ---------------- binding ----------------
    $setField = { param($name, $value) if ($ed.Loading -or -not $ed.List.Count) { return }; $ed.List[$ed.Sel][$name] = $value; $ed.Dirty = $true; $list.Invalidate() }
    $splitLines = { param($text) @($text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $bind = @(
        @($fName, { & $setField 'Label' $fName.Text }), @($fKey, { & $setField 'Key' $fKey.Text.Trim() }), @($fDir, { & $setField 'Dir' $fDir.Text.Trim() })
        @($fDesc, { & $setField 'Desc' $fDesc.Text }), @($fStop, { & $setField 'Stop' $fStop.Text.Trim() }), @($fUrl, { & $setField 'Url' $fUrl.Text.Trim() })
        ,@($fStart, { & $setField 'Start' (& $splitLines $fStart.Text) })
        ,@($fPorts, { & $setField 'Ports' @($fPorts.Text -split '[,;\s]+' | Where-Object { $_ }) })
        ,@($fLinks, { $h = @{}; foreach ($l in & $splitLines $fLinks.Text) { $n, $v = $l -split '\s*=\s*', 2; $h[$n.Trim()] = "$v".Trim() }; & $setField 'Links' $h })
        ,@($fDdev, { if ((& $dockerKind) -eq 'ddev') { & $setField 'Docker' ('ddev:' + $fDdev.Text.Trim()) } })
    )
    foreach ($b in $bind) { $b[0].Tag = $b[1]; $b[0].Add_TextChanged({ & $this.Tag }) }

    $refreshHost = {
        $p = $ed.List[$ed.Sel]
        $dirHint.Text = if ($p.Host -eq 'wsl') { "Linux-pad in WSL ($($script:Distro))" } else { 'Windows-pad' }
        $browse.Visible = $p.Host -eq 'win'
        $fDir.Parent.Width = if ($p.Host -eq 'win') { $fw - $browse.Width - (& $sz 10) } else { $fw }; $fDir.Width = $fDir.Parent.Width - (& $sz 22)
        $segHost.Invalidate()
    }
    $refreshDocker = {
        $fDdev.Parent.Visible = (& $dockerKind) -eq 'ddev'; $segDocker.Invalidate()
    }
    $select = {
        param([int]$i)
        $ed.Sel = $i; $ed.Loading = $true
        $has = $ed.List.Count -gt 0
        $p = if ($has) { $ed.List[$i] } else { @{} }
        $fName.Text = $p.Label; $fKey.Text = $p.Key; $fDir.Text = $p.Dir; $fDesc.Text = $p.Desc; $fStop.Text = $p.Stop; $fUrl.Text = $p.Url
        $fStart.Text = @($p.Start) -join "`r`n"; $fPorts.Text = @($p.Ports) -join ', '
        $fLinks.Text = (@($p.Links.Keys | Sort-Object) | ForEach-Object { "$_ = $($p.Links[$_])" }) -join "`r`n"
        $fDdev.Text = if ($p.Docker -like 'ddev:*') { $p.Docker.Substring(5) } else { '' }
        # Key, host and folder identify the running processes: lock them while the project runs.
        $locked = [bool]($has -and $running[$p.Orig])
        foreach ($tb in $fKey, $fDir) { $tb.ReadOnly = $locked; $tb.TabStop = -not $locked; $tb.BackColor = $script:Pal[$(if ($locked) { 'subtle' } else { 'bg' })]; $tb.Parent.Invalidate() }
        $segHost.Tag.Locked = $locked; $browse.Enabled = -not $locked
        $lockLbl.Text = if ($locked) { 'Draait: stop het project eerst om key, host of map te wijzigen.' } else { '' }
        $lockLbl.Left = $fx + $fw - $lockLbl.PreferredWidth
        foreach ($c in $formCtls) { $c.Enabled = $has }
        $ed.Loading = $false
        if ($has) { & $refreshHost; & $refreshDocker }
        $list.Height = [Math]::Max($listH, $ed.List.Count * $rowH); $list.Invalidate()
        $scroll.ScrollControlIntoView($list); if ($has) { $scroll.AutoScrollPosition = [Drawing.Point]::new(0, [Math]::Max(0, $i * $rowH - $listH + $rowH)) }
    }
    $doSave = {
        $errs = @(Save-DevProjects $ed.List)   # Export-DevConfig writes only the known fields, so Orig stays out
        if ($errs.Count) { & $showErrors $errs; return }
        $ed.Saved = $true; $ed.Dirty = $false; $dlg.Close()
    }

    & $select 0
    $dlg.Add_Shown({ $fName.Select($fName.TextLength, 0) })
    [void]$dlg.ShowDialog($owner)
    $dlg.Dispose()
    $ed.Saved
}
