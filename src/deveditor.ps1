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

# Returns $true when projects/groups were saved. $running: key -> $true for projects that run now.
function Show-DevProjectEditor($owner, [hashtable]$running = @{}) {
    $sz = { param($n) [int]($n * $script:Zoom) }
    $copy = { param($p) $c = $p.Clone(); $c.Links = $p.Links.Clone(); $c.Start = @($p.Start); $c.Ports = @($p.Ports); $c.Orig = $p.Key; $c }
    $ed = @{ List = [Collections.ArrayList]@(Get-DevProjects | ForEach-Object { & $copy $_ }); Sel = 0; Dirty = $false; Loading = $false; Saved = $false
             Tab = 'projects'; GSel = 0; MSel = -1 }
    # Group members point at the project objects in the editor, so renaming a key in the Projecten tab carries over.
    $ed.Groups = [Collections.ArrayList]@(foreach ($g in @(Get-DevGroups)) {
        @{ Key = $g.Key; Label = $g.Label; Members = @(foreach ($m in $g.Members) { $ed.List | Where-Object { $_.Orig -eq $m } }) } })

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
    $subLbl = $dlg.Controls[1]
    $segTab = New-KmSegment ($close.Left - (& $sz 380)) (& $sz 14) (& $sz 260) (& $sz 36) @(@('projects', 'Projecten'), @('groups', 'Groepen')) { $ed.Tab } { param($v) & $switchTab $v }
    $pasteBtn = New-KmButton '' ([string][char]0xE77F) 'icon' { & $pasteProject } 'Project plakken vanaf het klembord (bijvoorbeeld van een collega)'
    $pasteBtn.Location = [Drawing.Point]::new($close.Left - $pasteBtn.Width - (& $sz 16), (& $sz 14))
    $copyBtn = New-KmButton '' ([string][char]0xE8C8) 'icon' { & $copyProject } 'Project kopiëren naar het klembord'
    $copyBtn.Location = [Drawing.Point]::new($pasteBtn.Left - $copyBtn.Width - (& $sz 4), (& $sz 14))
    $dlg.Controls.AddRange(@($segTab, $pasteBtn, $copyBtn))
    $headerCount = $dlg.Controls.Count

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
            $g.DrawString("$($proj.Key) $([char]0xB7) $($proj.Host)$(if (($proj.Orig -and $running[$proj.Orig])) { " $([char]0xB7) draait" })", (Get-KmFont 7.5), $mb, 21 * $z, $y + 24 * $z)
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
        if (($p.Orig -and $running[$p.Orig])) { & $showErrors @("$($p.Label) draait nog: stop het project eerst."); return }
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

    # Everything added since the header belongs to the Projecten tab.
    $projCtls = @(for ($i = $headerCount; $i -lt $dlg.Controls.Count; $i++) { $dlg.Controls[$i] }) + @($copyBtn, $pasteBtn)

    # ---------------- groups tab ----------------
    $gp = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new(0, $listTop); Size = [Drawing.Size]::new($dlg.Width - 2, $btnY - $listTop + (& $sz 40)); BackColor = [Drawing.Color]::Transparent; Visible = $false }
    $dlg.Controls.Add($gp); $gp.SendToBack()   # behind Opslaan/Annuleren and the error text
    $gList = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new($pad, 0); Size = [Drawing.Size]::new($listW, $listH); BackColor = [Drawing.Color]::Transparent; Cursor = 'Hand' }
    Set-DoubleBuffer $gList
    $gList.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'; $z = $script:Zoom
        if (-not $ed.Groups.Count) {
            $mb = [Drawing.SolidBrush]::new($P['text-muted']); $g.DrawString("Nog geen groepen. Met Nieuw maak je er een,`nbijvoorbeeld api + frontend.", (Get-KmFont 8.5), $mb, 8 * $z, 8 * $z); $mb.Dispose(); return
        }
        for ($i = 0; $i -lt $ed.Groups.Count; $i++) {
            $grp = $ed.Groups[$i]; $y = $i * $rowH
            if ($i -eq $ed.GSel) { $pp = New-RoundPath 1 ($y + 2) ($this.Width - 3) ($rowH - 4) (10 * $z); $br = [Drawing.SolidBrush]::new($P['accent-soft']); $g.FillPath($br, $pp); $br.Dispose(); $pp.Dispose() }
            $tb = [Drawing.SolidBrush]::new($P['text']); $mb = [Drawing.SolidBrush]::new($P['text-muted'])
            $g.DrawString($(if ($grp.Label) { $grp.Label } else { '(nieuwe groep)' }), (Get-KmFont 9 'Bold'), $tb, [Drawing.RectangleF]::new(12 * $z, $y + 5 * $z, $this.Width - 18 * $z, 18 * $z))
            $g.DrawString("$($grp.Key) $([char]0xB7) $(@($grp.Members).Count) project(en)", (Get-KmFont 7.5), $mb, 13 * $z, $y + 24 * $z)
            $tb.Dispose(); $mb.Dispose()
        }
    })
    $gList.Add_MouseClick({ $i = [Math]::Floor($_.Y / $rowH); if ($i -lt $ed.Groups.Count) { & $selectGroup $i } })
    $gNew = New-KmButton 'Nieuw' ([string][char]0xE710) 'secondary' {
        [void]$ed.Groups.Add(@{ Key = ''; Label = ''; Members = @() }); $ed.Dirty = $true; & $selectGroup ($ed.Groups.Count - 1); $gName.Focus()
    } 'Nieuwe groep'
    $gDel = New-KmButton 'Verwijderen' ([string][char]0xE74D) 'danger' {
        if (-not $ed.Groups.Count) { return }
        $ed.Groups.RemoveAt($ed.GSel); $ed.Dirty = $true; & $selectGroup ([Math]::Min($ed.GSel, $ed.Groups.Count - 1))
    } 'Groep verwijderen (de projecten blijven staan)'
    $gBtnY = $btnY - $listTop
    $gDel.Location = [Drawing.Point]::new($pad + $listW - $gDel.Width, $gBtnY); $gNew.Location = [Drawing.Point]::new($gDel.Left - $gNew.Width - (& $sz 8), $gBtnY)
    $gp.Controls.AddRange(@($gList, $gNew, $gDel))

    $gCaption = { param($text, $hint, $x, $y)
        $l = New-KmLabel $text $x $y 8.5 'text' 'Bold'; $gp.Controls.Add($l)
        if ($hint) { $gp.Controls.Add((New-KmLabel $hint ($x + $l.PreferredWidth + (& $sz 6)) ($y + 1) 7.5 'text-muted')) } }
    $gField = { param($x, $y, $w) $tb = New-KmTextField $x ($y + (& $sz 20)) $w $fh; $gp.Controls.Add($tb.Parent); $tb }
    & $gCaption 'Naam' 'op de knop boven de kaarten' $fx 0; $gName = & $gField $fx 0 (& $sz 300)
    & $gCaption 'Key' 'a-z, 0-9, -' ($fx + (& $sz 312)) 0; $gKey = & $gField ($fx + (& $sz 312)) 0 (& $sz 190)
    & $gCaption 'Projecten' 'aanvinken; de volgorde is de startvolgorde, stoppen gaat andersom' $fx (& $sz 70)
    $mRowH = & $sz 36; $mTop = & $sz 92
    $members = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new($fx, $mTop); Size = [Drawing.Size]::new($fw - (& $sz 48), $listH - $mTop); BackColor = [Drawing.Color]::Transparent; Cursor = 'Hand'; AutoScroll = $true }
    Set-DoubleBuffer $members
    # Rows: the members in start order (ticked), then the other projects.
    $memberRows = { $grp = $ed.Groups[$ed.GSel]; if (-not $grp) { return @() }
        @($grp.Members) + @($ed.List | Where-Object { $_ -notin $grp.Members }) }
    $members.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'; $z = $script:Zoom
        $grp = $ed.Groups[$ed.GSel]; if (-not $grp) { return }
        $rows = @(& $memberRows); $nM = @($grp.Members).Count
        for ($i = 0; $i -lt $rows.Count; $i++) {
            $proj = $rows[$i]; $y = $i * $mRowH; $on = $i -lt $nM
            if ($i -eq $ed.MSel) { $pp = New-RoundPath 1 ($y + 2) ($this.Width - 3) ($mRowH - 4) (8 * $z); $br = [Drawing.SolidBrush]::new($P['accent-soft']); $g.FillPath($br, $pp); $br.Dispose(); $pp.Dispose() }
            $bx = 10 * $z; $by = $y + ($mRowH - 18 * $z) / 2; $bs = 18 * $z
            $cp = New-RoundPath $bx $by $bs $bs (5 * $z)
            if ($on) {
                $br = [Drawing.SolidBrush]::new($P['accent']); $g.FillPath($br, $cp); $br.Dispose()
                $sf = [Drawing.StringFormat]::new(); $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
                $ob = [Drawing.SolidBrush]::new($P['on-accent']); $g.DrawString([string][char]0xE73E, (Get-KmFont 8 -Icon), $ob, [Drawing.RectangleF]::new($bx, $by + 1, $bs, $bs), $sf); $ob.Dispose(); $sf.Dispose()
            } else { $pen = [Drawing.Pen]::new($P['border'], 1.5); $g.DrawPath($pen, $cp); $pen.Dispose() }
            $cp.Dispose()
            $tb = [Drawing.SolidBrush]::new($P[$(if ($on) { 'text' } else { 'text-muted' })]); $mb = [Drawing.SolidBrush]::new($P['text-muted'])
            $label = "$(if ($on) { "$($i + 1). " })$(if ($proj.Label) { $proj.Label } else { '(nieuw project)' })"
            $f = Get-KmFont 9 $(if ($on) { 'Bold' } else { 'Regular' })
            $g.DrawString($label, $f, $tb, 38 * $z, $y + ($mRowH - 18 * $z) / 2)
            $g.DrawString($proj.Key, (Get-KmFont 7.5), $mb, 46 * $z + $g.MeasureString($label, $f).Width, $y + ($mRowH - 14 * $z) / 2)
            $tb.Dispose(); $mb.Dispose()
        }
    })
    $members.Add_MouseClick({
        $grp = $ed.Groups[$ed.GSel]; if (-not $grp) { return }
        $rows = @(& $memberRows); $i = [Math]::Floor($_.Y / $mRowH); if ($i -ge $rows.Count) { return }
        $proj = $rows[$i]
        if ($_.X -lt 34 * $script:Zoom) {
            # Tick: append to the start order; untick: drop from it.
            $grp.Members = if ($proj -in $grp.Members) { @($grp.Members | Where-Object { -not [object]::ReferenceEquals($_, $proj) }) } else { @($grp.Members) + $proj }
            $ed.Dirty = $true
            $i = [array]::IndexOf(@(& $memberRows), $proj)
        }
        $ed.MSel = $i; $members.Invalidate(); $gList.Invalidate()
    })
    $moveMember = { param($d)
        $grp = $ed.Groups[$ed.GSel]; $m = [Collections.ArrayList]@($grp.Members); $i = $ed.MSel; $j = $i + $d
        if (-not $grp -or $i -lt 0 -or $i -ge $m.Count -or $j -lt 0 -or $j -ge $m.Count) { return }
        $item = $m[$i]; $m.RemoveAt($i); $m.Insert($j, $item); $grp.Members = @($m); $ed.MSel = $j; $ed.Dirty = $true; $members.Invalidate() }
    $mUp = New-KmButton '' ([string][char]0xE70E) 'icon' { & $moveMember -1 } 'Eerder starten'
    $mDown = New-KmButton '' ([string][char]0xE70D) 'icon' { & $moveMember 1 } 'Later starten'
    $mUp.Location = [Drawing.Point]::new($fx + $fw - $mUp.Width, $mTop); $mDown.Location = [Drawing.Point]::new($fx + $fw - $mDown.Width, $mTop + $mUp.Height + (& $sz 4))
    $gp.Controls.AddRange(@($members, $mUp, $mDown))
    $gFormCtls = @($gName.Parent, $gKey.Parent, $members, $mUp, $mDown)
    $gName.Add_TextChanged({ if (-not $ed.Loading -and $ed.Groups.Count) { $ed.Groups[$ed.GSel].Label = $gName.Text; $ed.Dirty = $true; $gList.Invalidate() } })
    $gKey.Add_TextChanged({ if (-not $ed.Loading -and $ed.Groups.Count) { $ed.Groups[$ed.GSel].Key = $gKey.Text.Trim(); $ed.Dirty = $true; $gList.Invalidate() } })
    $selectGroup = {
        param([int]$i)
        $ed.GSel = [Math]::Max(0, $i); $ed.MSel = -1; $ed.Loading = $true
        $grp = $ed.Groups[$ed.GSel]
        $gName.Text = $grp.Label; $gKey.Text = $grp.Key
        foreach ($c in $gFormCtls) { $c.Enabled = [bool]$grp }
        $ed.Loading = $false
        $members.AutoScrollMinSize = [Drawing.Size]::new(0, @(& $memberRows).Count * $mRowH)
        $gList.Invalidate(); $members.Invalidate()
    }
    $switchTab = {
        param($v)
        $ed.Tab = $v; $isG = $v -eq 'groups'
        # Projects removed in the Projecten tab drop out of the groups.
        foreach ($grp in $ed.Groups) { $grp.Members = @($grp.Members | Where-Object { $ed.List.Contains($_) }) }
        $dlg.SuspendLayout()
        foreach ($c in $projCtls) { $c.Visible = -not $isG }
        $gp.Visible = $isG
        $subLbl.Text = if ($isG) { 'Een groep start zijn projecten op volgorde en wacht telkens tot de hoofdpoort luistert.' } else { 'Wijzigingen gaan pas in na Opslaan. De volgorde bepaalt de toetsen 1-9.' }
        $dlg.ResumeLayout()
        if ($isG) { & $selectGroup $ed.GSel } else { & $select $ed.Sel }   # select restores the per-project visibility (browse, ddev name)
        $segTab.Invalidate()
    }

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
        $locked = [bool]($has -and ($p.Orig -and $running[$p.Orig]))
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
    # ---------------- copy / paste ----------------
    $note = { param($text) $lockLbl.Text = $text; $lockLbl.Left = $fx + $fw - $lockLbl.PreferredWidth }
    $copyProject = {
        $p = $ed.List[$ed.Sel]; if (-not $p) { return }
        [Windows.Forms.Clipboard]::SetText(((Format-DevProject $p 0) -join "`r`n"))
        & $note "$($p.Label) staat op het klembord."
    }
    $pasteProject = {
        try { $p = ConvertFrom-DevProjectText ([Windows.Forms.Clipboard]::GetText()) } catch { & $showErrors @($_.Exception.Message); return }
        $base = $p.Key; $n = 2
        while ($ed.List | Where-Object { $_.Key -eq $p.Key }) { $p.Key = "$base-$n"; $n++ }
        $p.Orig = $null
        [void]$ed.List.Add($p); $ed.Dirty = $true; & $select ($ed.List.Count - 1)
        & $showErrors @(Test-DevProject $p $ed.List)
        & $note 'Geplakt. Controleer de map: die verschilt per pc.'
    }

    $doSave = {
        foreach ($grp in $ed.Groups) { $grp.Members = @($grp.Members | Where-Object { $ed.List.Contains($_) }) }
        $groups = @(foreach ($grp in $ed.Groups) { @{ Key = $grp.Key; Label = $grp.Label; Members = @($grp.Members | ForEach-Object { $_.Key }) } })
        $errs = @(Save-DevProjects $ed.List $script:ConfigPath $groups)   # Export-DevConfig writes only the known fields, so Orig stays out
        if ($errs.Count) { & $showErrors $errs; return }
        $ed.Saved = $true; $ed.Dirty = $false; $dlg.Close()
    }

    & $select 0
    $dlg.Add_Shown({ $fName.Select($fName.TextLength, 0) })
    [void]$dlg.ShowDialog($owner)
    $dlg.Dispose()
    $ed.Saved
}
