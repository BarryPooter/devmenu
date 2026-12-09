# Website poller: external sites (sites.psd1 in the user folder) checked with a plain GET, and the dialog to edit them.
# Dot-sourced by devmenu.ps1 after devlib.ps1; the dialog uses the Km* helpers of devgui.ps1 and deveditor.ps1.
# Only GET requests: no credentials, no cookies, User-Agent "devmenu".

# Label and ink token per state, shared by the popup section and the dialog.
$script:SiteLook = @{ up = @('Online', 'success-ink'); warn = @('Waarschuwing', 'warning-ink'); down = @('Offline', 'danger-ink'); wait = @('Controleren...', 'text-muted') }

function Get-DevSitesPath { Join-Path $script:StateDir 'sites.psd1' }

# Sites as @{ Name; Url; Interval }; empty when there is no file yet. Wrap calls in @().
function Get-DevSites([string]$Path = (Get-DevSitesPath)) {
    if (-not (Test-Path $Path)) { return @() }
    foreach ($s in @((Import-PowerShellDataFile $Path).Sites | Where-Object { $_ })) {
        @{ Name = "$($s.Name)"; Url = "$($s.Url)"; Interval = $(if ($s.Interval) { [int]$s.Interval } else { 60 }) }
    }
}

# Dutch error messages; empty when the site is valid.
function Test-DevSite($S, $All) {
    $n = "$($S.Name)".Trim(); $name = if ($n) { $n } else { '(nieuwe website)' }
    if (-not $n) { 'Een website heeft geen naam.' }
    elseif (@($All | Where-Object { "$($_.Name)".Trim() -eq $n }).Count -gt 1) { "Website '$name' bestaat al." }
    if ($S.Url -notmatch '^https?://\S+$') { "${name}: URL moet met http:// of https:// beginnen." }
    if ("$($S.Interval)" -notmatch '^\d+$' -or [int]$S.Interval -lt 15 -or [int]$S.Interval -gt 3600) { "${name}: interval moet tussen 15 en 3600 seconden liggen." }
}

# Validate, write via a temp file, back up the old file. Returns the errors (empty = saved).
function Save-DevSites($Sites, [string]$Path = (Get-DevSitesPath)) {
    $errors = @(@(foreach ($s in $Sites) { Test-DevSite $s $Sites }) | Select-Object -Unique)
    if ($errors.Count) { return $errors }
    $q = { param($s) ConvertTo-PsdString $s }
    $out = [Collections.Generic.List[string]]::new()
    $out.Add('# Devmenu websites: each Url gets a GET every Interval seconds (15-3600). Edit them via the popup.')
    $out.Add('@{'); $out.Add('    Sites = @(')
    foreach ($s in $Sites) { $out.Add("        @{ Name = $(& $q $s.Name.Trim()); Url = $(& $q $s.Url.Trim()); Interval = $([int]$s.Interval) }") }
    $out.Add('    )'); $out.Add('}')
    $tmp = "$Path.tmp"
    [IO.File]::WriteAllText($tmp, ($out -join "`n") + "`n", [Text.UTF8Encoding]::new($false))
    try { [void](Import-PowerShellDataFile $tmp) } catch { Remove-Item $tmp; return @("Opslaan mislukt: het nieuwe bestand is ongeldig ($($_.Exception.Message)).") }
    if (Test-Path $Path) { Copy-Item $Path "$Path.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')" }
    Move-Item $tmp $Path -Force
    @()
}

# All GETs in parallel, 10 s at most. Name -> @{ Code (0 = no answer); Ms; Error }. Redirects are followed and
# certificates are checked: these are real sites, so an expired certificate counts as an outage.
function Invoke-DevSiteChecks($Sites, [int]$TimeoutSec = 10) {
    $handler = [Net.Http.HttpClientHandler]::new(); $handler.UseCookies = $false
    $client = [Net.Http.HttpClient]::new($handler); $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
    $out = @{}; $noAnswer = "Geen antwoord binnen $TimeoutSec s"
    try {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $pending = [Collections.Generic.List[object]]::new()
        foreach ($s in $Sites) {
            $req = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Get, $s.Url); [void]$req.Headers.UserAgent.TryParseAdd('devmenu')
            $pending.Add(@{ Name = $s.Name; Task = $client.SendAsync($req, [Net.Http.HttpCompletionOption]::ResponseHeadersRead) })
        }
        # WaitAny per answer, so every site gets its own response time.
        while ($pending.Count) {
            $left = $TimeoutSec * 1000 + 500 - $sw.ElapsedMilliseconds; if ($left -le 0) { break }
            $i = [Threading.Tasks.Task]::WaitAny([Threading.Tasks.Task[]]@($pending | ForEach-Object { $_.Task }), [int]$left)
            if ($i -lt 0) { break }
            $e = $pending[$i]; $pending.RemoveAt($i); $t = $e.Task
            $out[$e.Name] = if ($t.Status -eq 'RanToCompletion') { @{ Code = [int]$t.Result.StatusCode; Ms = $sw.ElapsedMilliseconds; Error = $null } }
                            elseif ($t.IsCanceled) { @{ Code = 0; Ms = $null; Error = $noAnswer } }
                            else { @{ Code = 0; Ms = $null; Error = $t.Exception.GetBaseException().Message } }
            if ($t.Status -eq 'RanToCompletion') { $t.Result.Dispose() }
        }
        foreach ($e in $pending) { $out[$e.Name] = @{ Code = 0; Ms = $null; Error = $noAnswer } }
    } finally { $client.Dispose() }
    $out
}

# up = below 400, warn = 4xx (for example a test site behind a password), down = 5xx or no answer.
function Get-DevSiteState($R) { if ($R.Code -ge 1 -and $R.Code -lt 400) { 'up' } elseif ($R.Code -ge 400 -and $R.Code -lt 500) { 'warn' } else { 'down' } }

# Folds a check result into the site's entry. Returns 'down' or 'up' when a notice is due, else $null.
# A site shows offline (and alerts) only after two failed checks in a row, so a single hiccup stays quiet;
# the very first check has nothing to fall back on and shows its own result.
function Update-DevSiteEntry([hashtable]$E, [hashtable]$R, [datetime]$Now = (Get-Date)) {
    $new = Get-DevSiteState $R
    $E.Code = $R.Code; $E.Ms = $R.Ms; $E.Error = $R.Error; $E.At = $Now
    if ($new -ne 'down') {
        $E.Fails = 0; $E.Since = $null; $E.State = $new
        if ($E.Alerted) { $E.Alerted = $false; return 'up' }
        return $null
    }
    $E.Fails = [int]$E.Fails + 1
    if ($E.Fails -eq 1) { $E.Since = $Now }
    if ($E.Fails -ge 2 -or -not $E.State) { $E.State = 'down' }
    if ($E.Fails -ge 2 -and -not $E.Alerted) { $E.Alerted = $true; return 'down' }
    $null
}

# Due for a check: never checked, interval passed, or 15 s after a first failure (to confirm it quickly).
function Test-DevSiteDue($E, $S, [datetime]$Now = (Get-Date)) {
    if (-not $E.At) { return $true }
    $wait = if ($E.Fails -eq 1) { [Math]::Min(15, $S.Interval) } else { $S.Interval }
    ($Now - $E.At).TotalSeconds -ge $wait
}

# "HTTP 200 · 123 ms" or the error, for rows, tooltips and notices.
function Format-DevSiteDetail($E) {
    $parts = @(if ($E.Code) { "HTTP $($E.Code)" } elseif ($E.Error) { $E.Error }) + @(if ($null -ne $E.Ms) { "$($E.Ms) ms" })
    $parts -join " $([char]0xB7) "
}

# ======================= dialog =======================

# Returns $true when the list was saved.
function Show-DevSitesDialog($owner) {
    $sz = { param($n) [int]($n * $script:Zoom) }
    $ed = @{ List = [Collections.ArrayList]@(@(Get-DevSites) | ForEach-Object { $_.Clone() }); Sel = 0; Dirty = $false; Loading = $false; Saved = $false }
    $W = & $sz 860; $H = & $sz 520; $pad = & $sz 24
    $dlg = New-KmDialog $W $H -NoEsc
    Register-KmColor $dlg 'BackColor' 'surface'
    $cancel = {
        if ($ed.Dirty -and [Windows.Forms.MessageBox]::Show($dlg, 'Je wijzigingen zijn nog niet opgeslagen. Toch sluiten?', 'Websites', 'YesNo', 'Question') -ne 'Yes') { return }
        $dlg.Close()
    }
    $dlg.Add_KeyDown({ if ($_.KeyCode -eq 'Escape') { & $cancel } })
    $dlg.Controls.Add((New-KmLabel 'Websites' $pad (& $sz 18) 13 'text' 'Bold'))
    $dlg.Controls.Add((New-KmLabel 'Het devmenu vraagt elke site met een gewone GET op en meldt het als hij twee keer op rij niet reageert.' ($pad + 2) (& $sz 48) 8.5 'text-muted'))
    $close = New-KmButton '' ([string][char]0xE711) 'icon' { & $cancel } 'Sluiten (Esc)'
    $close.Location = [Drawing.Point]::new($W - $close.Width - (& $sz 14), (& $sz 14)); $dlg.Controls.Add($close)

    # ---------------- left: list ----------------
    $rowH = & $sz 44; $listW = & $sz 300; $listTop = & $sz 90; $listH = & $sz 320
    $scroll = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new($pad, $listTop); Size = [Drawing.Size]::new($listW, $listH); AutoScroll = $true; BackColor = [Drawing.Color]::Transparent }
    $list = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new(0, 0); Width = $listW - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth; Height = $listH; BackColor = [Drawing.Color]::Transparent; Cursor = 'Hand' }
    Set-DoubleBuffer $list
    $list.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'; $z = $script:Zoom
        $tb = [Drawing.SolidBrush]::new($P['text']); $mb = [Drawing.SolidBrush]::new($P['text-muted'])
        if (-not $ed.List.Count) { $g.DrawString('Nog geen websites. Klik op Nieuw.', (Get-KmFont 8.5), $mb, 8 * $z, 12 * $z) }
        for ($i = 0; $i -lt $ed.List.Count; $i++) {
            $s = $ed.List[$i]; $y = $i * $rowH
            if ($i -eq $ed.Sel) {
                $pp = New-RoundPath 1 ($y + 2) ($this.Width - 3) ($rowH - 4) (10 * $z)
                $br = [Drawing.SolidBrush]::new($P['accent-soft']); $g.FillPath($br, $pp); $br.Dispose(); $pp.Dispose()
            }
            $label = if ($s.Name) { $s.Name } else { '(nieuwe website)' }
            $g.DrawString($label, (Get-KmFont 9 'Bold'), $tb, [Drawing.RectangleF]::new(12 * $z, $y + 5 * $z, $this.Width - 18 * $z, 18 * $z))
            $g.DrawString(($s.Url -replace '^https?://', ''), (Get-KmFont 7.5), $mb, [Drawing.RectangleF]::new(13 * $z, $y + 24 * $z, $this.Width - 18 * $z, 16 * $z))
        }
        $tb.Dispose(); $mb.Dispose()
    })
    $list.Add_MouseClick({ $i = [Math]::Floor($_.Y / $rowH); if ($i -lt $ed.List.Count) { & $select $i } })
    $scroll.Controls.Add($list); $dlg.Controls.Add($scroll)

    $btnY = $listTop + $listH + (& $sz 10)
    $new = New-KmButton 'Nieuw' ([string][char]0xE710) 'secondary' {
        [void]$ed.List.Add(@{ Name = ''; Url = 'https://'; Interval = 60 }); $ed.Dirty = $true
        & $select ($ed.List.Count - 1); $fName.Focus()
    } 'Website toevoegen'
    $del = New-KmButton 'Verwijderen' ([string][char]0xE74D) 'danger' {
        if (-not $ed.List.Count) { return }
        $ed.List.RemoveAt($ed.Sel); $ed.Dirty = $true; & $select ([Math]::Max(0, [Math]::Min($ed.Sel, $ed.List.Count - 1)))
    } 'Website uit de lijst halen'
    $del.Location = [Drawing.Point]::new($pad + $listW - $del.Width, $btnY); $new.Location = [Drawing.Point]::new($del.Left - $new.Width - (& $sz 8), $btnY)
    $dlg.Controls.AddRange(@($new, $del))

    # ---------------- right: form ----------------
    $fx = $pad + $listW + (& $sz 24); $fw = $W - $fx - $pad; $fh = & $sz 36
    $formCtls = [Collections.Generic.List[Windows.Forms.Control]]::new()
    $field = {
        param($text, $hint, $y, $w)
        $l = New-KmLabel $text $fx $y 8.5 'text' 'Bold'; $dlg.Controls.Add($l)
        if ($hint) { $dlg.Controls.Add((New-KmLabel $hint ($fx + $l.PreferredWidth + (& $sz 6)) ($y + 1) 7.5 'text-muted')) }
        $tb = New-KmTextField $fx ($y + (& $sz 20)) $w $fh; $dlg.Controls.Add($tb.Parent); $formCtls.Add($tb.Parent); $tb
    }
    $fName = & $field 'Naam' '' $listTop $fw
    $fUrl = & $field 'URL' 'http:// of https://' ($listTop + (& $sz 70)) $fw
    $fInt = & $field 'Interval' 'seconden, 15-3600' ($listTop + (& $sz 140)) (& $sz 140)
    $testLbl = New-KmLabel '' $fx ($listTop + (& $sz 262)) 8.5 'text-muted'
    $testLbl.AutoSize = $false; $testLbl.AutoEllipsis = $true; $testLbl.UseMnemonic = $false; $testLbl.Size = [Drawing.Size]::new($fw, (& $sz 40))
    $testBtn = New-KmButton 'Testen' ([string][char]0xE9D9) 'secondary' {
        $s = $ed.List[$ed.Sel]; if (-not $s -or $s.Url -notmatch '^https?://\S+$') { $testLbl.Text = 'Vul eerst een geldige URL in.'; return }
        if ($test.Handle) { return }
        $testLbl.Text = 'Testen...'; $testLbl.ForeColor = $script:Pal['text-muted']; $testBtn.Enabled = $false
        # In the background, so the dialog stays responsive for up to 10 s; $testTimer collects the answer.
        $test.Job = [PowerShell]::Create(); [void]$test.Job.AddScript({ param($lib, $url) . $lib; (Invoke-DevSiteChecks @(@{ Name = 'test'; Url = $url })).test }).AddArgument($sitesLib).AddArgument($s.Url)
        $test.Handle = $test.Job.BeginInvoke(); $testTimer.Start()
    } 'De URL nu een keer opvragen'
    $test = @{ Job = $null; Handle = $null }; $sitesLib = Join-Path $PSScriptRoot 'devsites.ps1'
    $testTimer = [Windows.Forms.Timer]@{ Interval = 200 }
    $testTimer.Add_Tick({
        if (-not $test.Handle.IsCompleted) { return }
        $testTimer.Stop()
        $r = try { $test.Job.EndInvoke($test.Handle) | Select-Object -First 1 } catch { @{ Code = 0; Error = $_.Exception.Message } }
        $test.Job.Dispose(); $test.Job = $null; $test.Handle = $null
        if ($dlg.IsDisposed) { return }
        $st = Get-DevSiteState $r
        $testLbl.Text = "$($script:SiteLook[$st][0]): $(Format-DevSiteDetail $r)"
        $testLbl.ForeColor = $script:Pal[$script:SiteLook[$st][1]]
        $testBtn.Enabled = $true
    })
    $testBtn.Location = [Drawing.Point]::new($fx, $listTop + (& $sz 216))
    $dlg.Controls.AddRange(@($testBtn, $testLbl)); $formCtls.Add($testBtn)

    # ---------------- bottom: errors + save ----------------
    $doSave = {
        $errs = @(Save-DevSites @($ed.List))
        if ($errs.Count) { $errLbl.Text = (@($errs) | Select-Object -First 3) -join "`n"; return }
        $ed.Saved = $true; $dlg.Close()
    }
    $save = New-KmButton 'Opslaan' ([string][char]0xE74E) 'primary' { & $doSave } 'Opslaan; nieuwe sites worden meteen gecontroleerd'
    $cancelBtn = New-KmButton 'Annuleren' '' 'secondary' { & $cancel }
    $save.Location = [Drawing.Point]::new($W - $pad - $save.Width, $btnY); $cancelBtn.Location = [Drawing.Point]::new($save.Left - $cancelBtn.Width - (& $sz 8), $btnY)
    $errLbl = [KmLabel]@{ AutoSize = $false; Font = (Get-KmFont 8 -Control); BackColor = [Drawing.Color]::Transparent; UseMnemonic = $false
                          Location = [Drawing.Point]::new($pad, $btnY + $save.Height + (& $sz 12)); Size = [Drawing.Size]::new($W - 2 * $pad, (& $sz 50)) }
    Register-KmColor $errLbl 'ForeColor' 'danger-ink'
    $dlg.Controls.AddRange(@($save, $cancelBtn, $errLbl))

    # ---------------- binding ----------------
    $setField = { param($name, $value) if ($ed.Loading -or -not $ed.List.Count) { return }; $ed.List[$ed.Sel][$name] = $value; $ed.Dirty = $true; $list.Invalidate() }
    $fName.Add_TextChanged({ & $setField 'Name' $fName.Text })
    $fUrl.Add_TextChanged({ & $setField 'Url' $fUrl.Text.Trim() })
    $fInt.Add_TextChanged({ & $setField 'Interval' $fInt.Text.Trim() })
    $select = {
        param([int]$i)
        $ed.Sel = $i; $ed.Loading = $true
        $s = $ed.List[$i]
        foreach ($c in $formCtls) { $c.Enabled = [bool]$s }
        $fName.Text = "$($s.Name)"; $fUrl.Text = "$($s.Url)"; $fInt.Text = "$($s.Interval)"; $testLbl.Text = ''
        $list.Height = [Math]::Max($listH, $ed.List.Count * $rowH); $list.Invalidate()
        $ed.Loading = $false
    }
    & $select 0
    [void]$dlg.ShowDialog($owner)
    $dlg.Dispose()
    $ed.Saved
}
