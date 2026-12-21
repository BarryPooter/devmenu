# Devmenu popup in the Het Keukenmagazijn house style (13 themes + theme picker).
# Dot-sourced by devmenu.ps1 (needs devlib.ps1, devssh.ps1, Invoke-Launcher, Open-DevUrl, $SshSync, Get-SshSyncLast).
# Theme data comes unchanged from the km-huisstijl repo: km\themas.json (labels) and km\km-thema.css (tokens).

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

# A Label that draws its text with GDI+ ClearType, like the painted text. Plain labels (GDI) render Inter
# without anti-aliasing at 100% scaling, which looks pixelated.
if (-not ('KmLabel' -as [type])) {
    $refs = @([Windows.Forms.Label], [Drawing.Graphics], [ComponentModel.Component]) | ForEach-Object { $_.Assembly.Location }
    $refs += [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -in 'System.Windows.Forms.Primitives', 'System.ComponentModel.Primitives', 'System.Drawing.Primitives', 'System.Runtime', 'netstandard' } | ForEach-Object Location
    Add-Type -ReferencedAssemblies ($refs | Select-Object -Unique) -TypeDefinition @'
public class KmLabel : System.Windows.Forms.Label {
    public KmLabel() { UseCompatibleTextRendering = true; }
    protected override void OnPaint(System.Windows.Forms.PaintEventArgs e) {
        e.Graphics.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
        base.OnPaint(e);
    }
}
'@
}

# Text size choices (theme picker) -> zoom factor; also used by the notes window.
$script:TextSizes = @{ klein = 0.9; normaal = 1.0; groot = 1.125 }

# ======================= theme data =======================

function ConvertTo-Oklab([Drawing.Color]$c) {
    $lin = { param($v) $v = $v / 255.0; if ($v -le 0.04045) { $v / 12.92 } else { [Math]::Pow(($v + 0.055) / 1.055, 2.4) } }
    $r = & $lin $c.R; $g = & $lin $c.G; $b = & $lin $c.B
    $l = [Math]::Cbrt(0.4122214708 * $r + 0.5363325363 * $g + 0.0514459929 * $b)
    $m = [Math]::Cbrt(0.2119034982 * $r + 0.6806995451 * $g + 0.1073969566 * $b)
    $s = [Math]::Cbrt(0.0883024619 * $r + 0.2817188376 * $g + 0.6299787005 * $b)
    @((0.2104542553 * $l + 0.7936177850 * $m - 0.0040720468 * $s),
      (1.9779984951 * $l - 2.4285922050 * $m + 0.4505937099 * $s),
      (0.0259040371 * $l + 0.7827717662 * $m - 0.8086757660 * $s))
}

function ConvertFrom-Oklab([double[]]$lab) {
    $l = [Math]::Pow($lab[0] + 0.3963377774 * $lab[1] + 0.2158037573 * $lab[2], 3)
    $m = [Math]::Pow($lab[0] - 0.1055613458 * $lab[1] - 0.0638541728 * $lab[2], 3)
    $s = [Math]::Pow($lab[0] - 0.0894841775 * $lab[1] - 1.2914855480 * $lab[2], 3)
    $gam = { param($v) $v = if ($v -le 0.0031308) { 12.92 * $v } else { 1.055 * [Math]::Pow($v, 1 / 2.4) - 0.055 }; [int][Math]::Round([Math]::Min(1.0, [Math]::Max(0.0, $v)) * 255) }
    [Drawing.Color]::FromArgb((& $gam (4.0767416621 * $l - 3.3077115913 * $m + 0.2309699292 * $s)),
                              (& $gam (-1.2684380046 * $l + 2.6097574011 * $m - 0.3413193965 * $s)),
                              (& $gam (-0.0041960863 * $l - 0.7034186147 * $m + 1.7076147010 * $s)))
}

# CSS color-mix(in oklab, A p%, B)
function Get-OklabMix([Drawing.Color]$a, [double]$pct, [Drawing.Color]$b) {
    $x = ConvertTo-Oklab $a; $y = ConvertTo-Oklab $b; $t = $pct / 100
    ConvertFrom-Oklab @(($x[0] * $t + $y[0] * (1 - $t)), ($x[1] * $t + $y[1] * (1 - $t)), ($x[2] * $t + $y[2] * (1 - $t)))
}

function Get-KmThemes {
    $dir = Join-Path $PSScriptRoot 'km'
    $meta = Get-Content (Join-Path $dir 'themas.json') -Raw | ConvertFrom-Json
    $css = Get-Content (Join-Path $dir 'km-thema.css') -Raw
    # Derived tokens (accent scale, -soft, -ink) are color-mix rules in the css; read them once.
    $mixes = [regex]::Matches($css, '--km-([\w-]+):\s*color-mix\(in oklab,\s*var\(--km-([\w-]+)\)\s*(\d+)%,\s*var\(--km-([\w-]+)\)\)')
    $themes = foreach ($t in $meta.themas) {
        $block = [regex]::Match($css, 'html\[data-theme="' + [regex]::Escape($t.key) + '"\]\s*\{([^}]*)\}').Groups[1].Value
        $tok = @{}
        foreach ($m in [regex]::Matches($block, '--km-([\w-]+):\s*(#[0-9a-fA-F]{6})')) { $tok[$m.Groups[1].Value] = [Drawing.ColorTranslator]::FromHtml($m.Groups[2].Value) }
        for ($pass = 0; $pass -lt 3; $pass++) {
            foreach ($m in $mixes) {
                $n = $m.Groups[1].Value; $a = $tok[$m.Groups[2].Value]; $b = $tok[$m.Groups[4].Value]
                if (-not $tok.ContainsKey($n) -and $a -and $b) { $tok[$n] = Get-OklabMix $a ([double]$m.Groups[3].Value) $b }
            }
        }
        [pscustomobject]@{ Key = $t.key; Label = $t.label; Desc = $t.omschrijving; Mode = $t.mode; Group = $t.groep; T = $tok }
    }
    # Keukenmagazijn themes first (Light = default), then the rest in file order.
    @($themes | Where-Object Group -eq 'km') + @($themes | Where-Object Group -ne 'km')
}

# ======================= drawing helpers =======================

function New-RoundPath([float]$x, [float]$y, [float]$w, [float]$h, [float]$rad) {
    $p = [Drawing.Drawing2D.GraphicsPath]::new()
    $d = [Math]::Min($rad * 2, [Math]::Min($w, $h))
    if ($d -le 0) { $p.AddRectangle([Drawing.RectangleF]::new($x, $y, $w, $h)); return $p }
    $p.AddArc($x, $y, $d, $d, 180, 90); $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90); $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure(); $p
}

function Set-DoubleBuffer($ctl) {
    $ctl.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'NonPublic,Instance').SetValue($ctl, $true)
}

function Get-Alpha([Drawing.Color]$c, [int]$a) { [Drawing.Color]::FromArgb($a, $c) }

# Soft drop shadow approximating the css box-shadows.
function Add-KmShadow($g, [float]$x, [float]$y, [float]$w, [float]$h, [float]$rad, [string]$kind) {
    $layers = switch ($kind) {
        'sm'   { @(@(1, 0, 22), @(2, 1, 10)) }
        'md'   { @(@(2, 0, 20), @(4, 2, 12), @(6, 3, 6)) }
        'vice' { @(@(4, 2, 18), @(8, 5, 12), @(12, 8, 7)) }
    }
    $base = if ($kind -eq 'vice') { [Drawing.Color]::FromArgb(106, 63, 181) } else { [Drawing.Color]::Black }
    foreach ($l in $layers) {
        $p = New-RoundPath ($x - $l[1] / 2) ($y + $l[0]) ($w + $l[1]) $h ($rad + $l[1] / 2)
        $br = [Drawing.SolidBrush]::new((Get-Alpha $base $l[2])); $g.FillPath($br, $p); $br.Dispose(); $p.Dispose()
    }
}

function Add-Quad($path, [Drawing.PointF]$p0, [float]$cx, [float]$cy, [float]$x, [float]$y) {
    $c1 = [Drawing.PointF]::new($p0.X + 2 / 3 * ($cx - $p0.X), $p0.Y + 2 / 3 * ($cy - $p0.Y))
    $c2 = [Drawing.PointF]::new($x + 2 / 3 * ($cx - $x), $y + 2 / 3 * ($cy - $y))
    $path.AddBezier($p0, $c1, $c2, [Drawing.PointF]::new($x, $y)); [Drawing.PointF]::new($x, $y)
}

# Vice City extra: sun, skyline, palms and water (port of the svg in km-componenten.css, 260x150, opacity .5).
function Draw-ViceSkyline($g, [float]$ox, [float]$oy, [float]$scale) {
    $st = $g.Save()
    $g.TranslateTransform($ox, $oy); $g.ScaleTransform($scale, $scale)
    $a = 128
    $sun = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.PointF]::new(0, 50), [Drawing.PointF]::new(0, 134),
        [Drawing.Color]::FromArgb($a, 255, 179, 107), [Drawing.Color]::FromArgb($a, 232, 69, 143))
    $g.FillEllipse($sun, 88, 50, 84, 84); $sun.Dispose()
    $bld = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb($a, 180, 143, 214))
    foreach ($r in @(@(72, 84, 14, 44), @(88, 62, 16, 66), @(106, 90, 12, 38), @(120, 48, 16, 80), @(125, 40, 6, 8), @(138, 72, 20, 56), @(160, 94, 12, 34), @(174, 66, 16, 62))) {
        $g.FillRectangle($bld, $r[0], $r[1], $r[2], $r[3])
    }
    $bld.Dispose()
    $palmCol = [Drawing.Color]::FromArgb($a, 107, 63, 143)
    $leaves = @(@(-16, -14, -36, -6, -16, -10, 0, 2), @(-10, -22, -26, -26, -8, -18, -2, 2), @(10, -24, 28, -26, 12, -16, 2, 2),
                @(20, -12, 38, -2, 18, -6, 0, 2), @(-6, 6, -20, 18, -8, 6, 0, 2), @(8, 6, 22, 16, 8, 4, 0, 2))
    foreach ($palm in @(@(40, 72, 1), @(198, 94, 0.65), @(228, 60, 1.15))) {
        $ps = $g.Save(); $g.TranslateTransform($palm[0], $palm[1]); $g.ScaleTransform($palm[2], $palm[2])
        $trunk = [Drawing.Drawing2D.GraphicsPath]::new(); [void](Add-Quad $trunk ([Drawing.PointF]::new(-6, 72)) -10 36 0 0)
        $pen = [Drawing.Pen]::new($palmCol, 4); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $g.DrawPath($pen, $trunk); $pen.Dispose(); $trunk.Dispose()
        $br = [Drawing.SolidBrush]::new($palmCol)
        foreach ($l in $leaves) {
            $p = [Drawing.Drawing2D.GraphicsPath]::new()
            $pt = Add-Quad $p ([Drawing.PointF]::new(0, 0)) $l[0] $l[1] $l[2] $l[3]
            [void](Add-Quad $p $pt $l[4] $l[5] $l[6] $l[7]); $p.CloseFigure(); $g.FillPath($br, $p); $p.Dispose()
        }
        $br.Dispose(); $g.Restore($ps)
    }
    $water = [Drawing.Drawing2D.GraphicsPath]::new()
    $pt = Add-Quad $water ([Drawing.PointF]::new(0, 128)) 65 120 130 126
    $pt = Add-Quad $water $pt 195 132 260 122
    $water.AddLine(260, 122, 260, 150); $water.AddLine(260, 150, 0, 150); $water.CloseFigure()
    $wb = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb($a, 154, 111, 201)); $g.FillPath($wb, $water); $wb.Dispose(); $water.Dispose()
    $rb = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb($a, 251, 211, 224))
    $g.FillRectangle($rb, 92, 134, 76, 2); $g.FillRectangle($rb, 110, 140, 40, 2); $rb.Dispose()
    $g.Restore($st)
}

function Get-ViceBand([float]$x, [float]$w) {
    $b = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.PointF]::new($x, 0), [Drawing.PointF]::new($x + $w, 0), [Drawing.Color]::Black, [Drawing.Color]::Black)
    $cb = [Drawing.Drawing2D.ColorBlend]::new(3)
    $cb.Colors = @([Drawing.ColorTranslator]::FromHtml('#8f7ee6'), [Drawing.ColorTranslator]::FromHtml('#e8458f'), [Drawing.ColorTranslator]::FromHtml('#ffb36b'))
    $cb.Positions = @(0.0, 0.5, 1.0); $b.InterpolationColors = $cb; $b
}

# ======================= controls =======================

# Fonts are in pixels: GDI+ would scale points with the system DPI, not the DPI of the monitor the window is on.
# -Control: for a control's Font property. WinForms scales those itself by the monitor DPI, so leave that factor out.
function Get-KmFont([float]$size, [string]$style = 'Regular', [switch]$Icon, [switch]$Mono, [switch]$Control) {
    $name = if ($Icon) { $script:IconFont } elseif ($Mono) { 'Cascadia Mono' } else { $script:FontName }
    $k = "$name|$size|$style|$Control"
    $px = $size * 96 / 72 * $script:Zoom
    if ($Control -and $script:Dpi) { $px /= $script:Dpi }
    if (-not $script:FontCache[$k]) { $script:FontCache[$k] = [Drawing.Font]::new($name, [float]$px, [Drawing.FontStyle]$style, [Drawing.GraphicsUnit]::Pixel) }
    $script:FontCache[$k]
}

function New-KmLabel([string]$text, [int]$x, [int]$y, [float]$size = 9, [string]$token = 'text', [string]$style = 'Regular') {
    $l = [KmLabel]@{ Text = $text; Location = [Drawing.Point]::new($x, $y); AutoSize = $true; Font = (Get-KmFont $size $style -Control)
                                 BackColor = [Drawing.Color]::Transparent; UseMnemonic = $false }
    Register-KmColor $l 'ForeColor' $token
    $l
}

# Remember which control property follows which token, so a theme switch can recolor live.
function Register-KmColor($ctl, [string]$prop, [string]$token) {
    $script:Themed.Add(@{ Ctl = $ctl; Prop = $prop; Token = $token })
    $ctl.$prop = $script:Pal[$token]
}

# Variants: primary | secondary | danger | icon | ghost. Painted by hand for radius and hover states.
function New-KmButton([string]$text, [string]$icon, [string]$variant, [scriptblock]$onClick, [string]$tip) {
    $p = [Windows.Forms.Panel]@{ BackColor = [Drawing.Color]::Transparent; Cursor = 'Hand' }
    Set-DoubleBuffer $p
    $p.Tag = @{ Text = $text; Icon = $icon; Variant = $variant; Hover = $false; Token = 'text'; Click = $onClick; Key = $null }
    $z = $script:Zoom
    if ($variant -eq 'icon') { $p.Size = [Drawing.Size]::new([int](36 * $z), [int](36 * $z)) }
    else { $p.Height = [int]($(if ($variant -eq 'ghost') { 28 } else { 36 }) * $z); Set-KmButtonText $p $text }
    if ($tip) { $script:Tips.SetToolTip($p, $tip) }
    $p.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
    $p.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Invalidate() })
    $p.Add_Click({ & $this.Tag.Click $this })
    $p.Add_EnabledChanged({ $this.Invalidate() })
    $p.Add_Paint({
        $t = $this.Tag; $g = $_.Graphics; $P = $script:Pal
        $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
        $rad = if ($t.Variant -in 'icon', 'ghost') { 8 } else { 12 }
        $path = New-RoundPath 0.5 0.5 ($this.Width - 1.5) ($this.Height - 1.5) ($rad * $script:Zoom)
        $fg = $P[$t.Token]
        switch ($t.Variant) {
            'secondary' {
                $br = [Drawing.SolidBrush]::new($P['surface']); $g.FillPath($br, $path); $br.Dispose()
                $pen = [Drawing.Pen]::new($(if ($t.Hover) { $P['accent'] } else { $P['border'] })); $g.DrawPath($pen, $path); $pen.Dispose()
                $fg = $P['text']
            }
            'primary' {
                $fill = if ($t.Hover -and $P['accent-600']) { $P['accent-600'] } else { $P['accent'] }
                $br = [Drawing.SolidBrush]::new($fill); $g.FillPath($br, $path); $br.Dispose()
                $fg = $P['on-accent']
            }
            'danger' {
                $br = [Drawing.SolidBrush]::new($(if ($t.Hover) { $P['danger'] } else { $P['danger-soft'] })); $g.FillPath($br, $path); $br.Dispose()
                $fg = if ($t.Hover) { [Drawing.Color]::White } else { $P['danger-ink'] }
            }
            default {
                if ($t.Hover) { $br = [Drawing.SolidBrush]::new($P['subtle']); $g.FillPath($br, $path); $br.Dispose() }
                if ($t.Variant -eq 'icon') { $fg = if ($t.Hover) { $P['text'] } else { $P['text-muted'] } }
            }
        }
        $path.Dispose()
        if (-not $this.Enabled) { $fg = $P['text-muted'] }
        $br = [Drawing.SolidBrush]::new($fg)
        $sf = [Drawing.StringFormat]::new(); $sf.LineAlignment = 'Center'
        if ($t.Variant -eq 'icon') {
            $sf.Alignment = 'Center'
            $g.DrawString($t.Icon, (Get-KmFont 11 -Icon), $br, [Drawing.RectangleF]::new(0, 1, $this.Width, $this.Height), $sf)
        } else {
            $f = Get-KmFont 9 'Bold'
            $tw = $g.MeasureString($t.Text, $f).Width
            $iw = if ($t.Icon) { 22 * $script:Zoom } else { 0 }
            $x = ($this.Width - $tw - $iw) / 2
            if ($t.Icon) { $g.DrawString($t.Icon, (Get-KmFont 9 -Icon), $br, [Drawing.RectangleF]::new($x, 1, $iw, $this.Height), $sf) }
            $g.DrawString($t.Text, $f, $br, [Drawing.RectangleF]::new($x + $iw, 0, $tw + 4, $this.Height), $sf)
        }
        $br.Dispose(); $sf.Dispose()
    })
    $p
}

# New text for a KmButton; the width follows the text.
function Set-KmButtonText($btn, [string]$text) {
    $btn.Tag.Text = $text
    $btn.Width = [Windows.Forms.TextRenderer]::MeasureText($text, (Get-KmFont 9 'Bold')).Width + [int]($(if ($btn.Tag.Icon) { 46 } else { 24 }) * $script:Zoom)
    $btn.Invalidate()
}

# Borderless themed dialog: surface fill with a border, drag anywhere, rounded corners, Esc closes (unless -NoEsc).
function New-KmDialog([int]$w, [int]$h, [switch]$NoEsc) {
    $dlg = [Windows.Forms.Form]@{ FormBorderStyle = 'None'; StartPosition = 'CenterParent'; ShowInTaskbar = $false; KeyPreview = $true; Width = $w; Height = $h; Font = (Get-KmFont 9 -Control); AutoScaleMode = 'None' }
    Set-DoubleBuffer $dlg
    $dlg.Add_Shown({ $pref = 2; [void][DevWin]::DwmSetWindowAttribute($this.Handle, 33, [ref]$pref, 4) })
    if (-not $NoEsc) { $dlg.Add_KeyDown({ if ($_.KeyCode -eq 'Escape') { $this.Close() } }) }
    $dlg.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $g.Clear($P['surface'])
        $pen = [Drawing.Pen]::new($P['border']); $g.DrawRectangle($pen, 0, 0, $this.Width - 1, $this.Height - 1); $pen.Dispose()
    })
    $dlg.Add_MouseDown({ if ($_.Button -eq 'Left') { [void][DevWin]::ReleaseCapture(); [void][DevWin]::SendMessage($this.Handle, 0xA1, 2, 0) } })
    $dlg
}

# Pill-shaped segment control. $options = @(@(value, label), ...); $get returns the active value.
function New-KmSegment([int]$x, [int]$y, [int]$w, [int]$h, $options, [scriptblock]$get, [scriptblock]$set) {
    $seg = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new($x, $y); Size = [Drawing.Size]::new($w, $h); BackColor = [Drawing.Color]::Transparent; Cursor = 'Hand' }
    Set-DoubleBuffer $seg
    $seg.Tag = @{ Opt = $options; Get = $get; Set = $set; Locked = $false }
    $seg.Add_Paint({
        $P = $script:Pal; $t = $this.Tag; $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
        $h = $this.Height; $w = $this.Width; $n = $t.Opt.Count; $part = ($w - 8) / $n; $cur = & $t.Get
        $bg = New-RoundPath 0 0 ($w - 1) ($h - 1) ($h / 2); $br = [Drawing.SolidBrush]::new($P['subtle']); $g.FillPath($br, $bg); $br.Dispose(); $bg.Dispose()
        $sf = [Drawing.StringFormat]::new(); $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
        for ($i = 0; $i -lt $n; $i++) {
            $x = 4 + $i * $part; $active = $t.Opt[$i][0] -eq $cur
            if ($active) {
                Add-KmShadow $g $x 3 $part ($h - 7) (($h - 7) / 2) 'sm'
                $pp = New-RoundPath $x 3 $part ($h - 7) (($h - 7) / 2); $b2 = [Drawing.SolidBrush]::new($P['surface']); $g.FillPath($b2, $pp); $b2.Dispose(); $pp.Dispose()
            }
            $tok = if ($active -and -not $t.Locked) { 'text' } else { 'text-muted' }
            $tb = [Drawing.SolidBrush]::new($P[$tok])
            $g.DrawString($t.Opt[$i][1], (Get-KmFont 8.5 $(if ($active) { 'Bold' } else { 'Regular' })), $tb, [Drawing.RectangleF]::new($x, 0, $part, $h), $sf); $tb.Dispose()
        }
        $sf.Dispose()
    })
    $seg.Add_MouseClick({
        $t = $this.Tag; if ($t.Locked) { return }
        $i = [Math]::Min($t.Opt.Count - 1, [Math]::Max(0, [Math]::Floor(($_.X - 4) / (($this.Width - 8) / $t.Opt.Count))))
        & $t.Set $t.Opt[$i][0]; $this.Invalidate()
    })
    $seg
}

# ======================= port conflict =======================

# Asks what to do when the ports of a project are taken. $F comes from Format-DevPortConflict.
# Returns $true for the go button ("X stoppen en Y starten" or "Toch starten"); Esc and Annuleren return $false.
function Show-DevPortConflict($owner, $F) {
    $dlg = New-DevPortConflictDialog $F
    if ($owner -and $owner.Visible) { [void]$dlg.ShowDialog($owner) }
    else { $dlg.StartPosition = 'CenterScreen'; $dlg.TopMost = $true; [void]$dlg.ShowDialog() }   # started from the tray
    $ok = [bool]$dlg.Tag
    $dlg.Dispose()
    $ok
}

function New-DevPortConflictDialog($F) {
    $sz = { param($n) [int]($n * $script:Zoom) }
    $pad = & $sz 24; $gap = & $sz 10
    $go = New-KmButton $F.Choice ([string][char]0xE768) $(if ($F.Stop.Count -or $F.Kill.Count) { 'danger' } else { 'primary' }) { $d = $args[0].FindForm(); $d.Tag = $true; $d.Close() }
    $cancel = New-KmButton 'Annuleren' '' 'secondary' { $args[0].FindForm().Close() } 'Niets stoppen of starten (Esc)'
    $w = [Math]::Max((& $sz 560), $go.Width + $cancel.Width + $gap + 2 * $pad)
    $dlg = New-KmDialog $w (& $sz 200)
    $dlg.Tag = $false
    Register-KmColor $dlg 'BackColor' 'surface'
    $title = New-KmLabel 'Poort al in gebruik' $pad (& $sz 18) 13 'text' 'Bold'
    $text = New-KmLabel $F.Text ($pad + 2) (& $sz 56) 9.5 'text'
    $text.MaximumSize = [Drawing.Size]::new($w - 2 * $pad, 0)
    $btnY = $text.Top + $text.GetPreferredSize([Drawing.Size]::new($w - 2 * $pad, 0)).Height + (& $sz 22)
    $go.Location = [Drawing.Point]::new($w - $pad - $go.Width, $btnY)
    $cancel.Location = [Drawing.Point]::new($go.Left - $gap - $cancel.Width, $btnY)
    $dlg.Height = $btnY + $go.Height + $pad
    $dlg.Controls.AddRange(@($title, $text, $cancel, $go))
    $dlg
}

# ======================= theme picker =======================

function Show-KmThemePicker($owner, [scriptblock]$onTheme, [scriptblock]$onSize) {
    $z = $script:Zoom
    $cols = 3; $cw = [int](236 * $z); $ch = [int](140 * $z); $gap = [int](12 * $z); $pad = [int](24 * $z)
    $rows = [Math]::Ceiling($script:Themes.Count / $cols)
    $top = [int](128 * $z)
    $dlg = New-KmDialog ($pad * 2 + $cols * $cw + ($cols - 1) * $gap) ($top + $rows * ($ch + $gap) + $pad)

    $build = {
        $dlg.SuspendLayout(); $dlg.Controls.Clear()
        $P = $script:Pal
        $dlg.BackColor = $P['surface']
        $mk = { param($text, $x, $y, $size, $color, $style = 'Regular')
            [KmLabel]@{ Text = $text; Location = [Drawing.Point]::new($x, $y); AutoSize = $true; Font = (Get-KmFont $size $style -Control); ForeColor = $color; BackColor = [Drawing.Color]::Transparent } }
        $dlg.Controls.Add((& $mk 'Thema kiezen' $pad ([int](18 * $z)) 13 $P['text'] 'Bold'))
        $dlg.Controls.Add((& $mk 'Je keuze wordt meteen toegepast en bewaard.' ($pad + 2) ([int](48 * $z)) 8.5 $P['text-muted']))
        $close = New-KmButton '' ([string][char]0xE711) 'icon' { $dlg.Close() } 'Sluiten (Esc)'
        $close.Location = [Drawing.Point]::new($dlg.Width - $close.Width - [int](14 * $z), [int](14 * $z)); $dlg.Controls.Add($close)

        # Text size: segment control (pill on subtle, active part = surface + shadow).
        $dlg.Controls.Add((& $mk 'Tekstgrootte' $pad ([int](84 * $z)) 9 $P['text'] 'Bold'))
        $seg = New-KmSegment ($pad + [int](100 * $z)) ([int](78 * $z)) ([int](264 * $z)) ([int](32 * $z)) @(@('klein', 'Klein'), @('normaal', 'Normaal'), @('groot', 'Groot')) {
            $script:Cfg.TextSize } { param($size) if ($size -ne $script:Cfg.TextSize) { & $onSize $size; $dlg.Close() } }
        $dlg.Controls.Add($seg)

        for ($i = 0; $i -lt $script:Themes.Count; $i++) {
            $th = $script:Themes[$i]
            $card = [Windows.Forms.Panel]@{ Size = [Drawing.Size]::new($cw, $ch); BackColor = [Drawing.Color]::Transparent; Cursor = 'Hand'
                                            Location = [Drawing.Point]::new($pad + ($i % $cols) * ($cw + $gap), $top + [Math]::Floor($i / $cols) * ($ch + $gap)) }
            Set-DoubleBuffer $card
            $card.Tag = @{ Theme = $th; Hover = $false }
            $card.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
            $card.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Invalidate() })
            $card.Add_Click({ & $onTheme $this.Tag.Theme.Key; & $build })
            $card.Add_Paint({
                $P = $script:Pal; $g = $_.Graphics; $th = $this.Tag.Theme; $z = $script:Zoom
                $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
                $sel = $th.Key -eq $script:Cfg.Theme
                $lift = if ($this.Tag.Hover) { 2 } else { 0 }
                $x = 3; $y = 3 - $lift + 2; $w = $this.Width - 7; $h = $this.Height - 10
                if ($sel -or $this.Tag.Hover) { Add-KmShadow $g $x $y $w $h (16 * $z) 'md' }
                $path = New-RoundPath $x $y $w $h (16 * $z)
                $br = [Drawing.SolidBrush]::new($P['surface']); $g.FillPath($br, $path); $br.Dispose()
                $pen = [Drawing.Pen]::new($(if ($sel) { $P['accent'] } else { $P['border'] }), 2); $g.DrawPath($pen, $path); $pen.Dispose(); $path.Dispose()
                # Four swatches: light = bg, accent, accent-2, text; dark = bg, surface, accent, text.
                $sw = if ($th.Mode -eq 'dark') { 'bg', 'surface', 'accent', 'text' } else { 'bg', 'accent', 'accent-2', 'text' }
                $d = 20 * $z
                for ($s = 0; $s -lt 4; $s++) {
                    $sx = $x + 14 * $z + $s * ($d + 6 * $z); $sy = $y + 14 * $z
                    $b = [Drawing.SolidBrush]::new($th.T[$sw[$s]]); $g.FillEllipse($b, $sx, $sy, $d, $d); $b.Dispose()
                    $op = [Drawing.Pen]::new((Get-Alpha $P['text'] 50)); $g.DrawEllipse($op, $sx, $sy, $d, $d); $op.Dispose()
                }
                $tb = [Drawing.SolidBrush]::new($P['text'])
                $g.DrawString($th.Label, (Get-KmFont 9.5 'Bold'), $tb, $x + 12 * $z, $y + 44 * $z); $tb.Dispose()
                $mb = [Drawing.SolidBrush]::new($P['text-muted'])
                $g.DrawString($th.Desc, (Get-KmFont 7.5), $mb, [Drawing.RectangleF]::new($x + 13 * $z, $y + 64 * $z, $w - 26 * $z, $h - 66 * $z)); $mb.Dispose()
                if ($th.Key -eq 'keukenmagazijn-light') {
                    $pf = Get-KmFont 7 'Bold'; $pw = $g.MeasureString('standaard', $pf).Width + 12 * $z
                    $pp = New-RoundPath ($x + $w - $pw - 40 * $z) ($y + 15 * $z) $pw (18 * $z) (9 * $z)
                    $pb = [Drawing.SolidBrush]::new($P['accent-soft']); $g.FillPath($pb, $pp); $pb.Dispose(); $pp.Dispose()
                    $sf = [Drawing.StringFormat]::new(); $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
                    $tb = [Drawing.SolidBrush]::new($P['text']); $g.DrawString('standaard', $pf, $tb, [Drawing.RectangleF]::new($x + $w - $pw - 40 * $z, $y + 15 * $z, $pw, 18 * $z), $sf); $tb.Dispose(); $sf.Dispose()
                }
                if ($sel) {
                    $cd = 22 * $z; $cx = $x + $w - $cd - 12 * $z; $cy = $y + 13 * $z
                    $cb = [Drawing.SolidBrush]::new($P['accent']); $g.FillEllipse($cb, $cx, $cy, $cd, $cd); $cb.Dispose()
                    $sf = [Drawing.StringFormat]::new(); $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
                    $ob = [Drawing.SolidBrush]::new($P['on-accent']); $g.DrawString([string][char]0xE73E, (Get-KmFont 8 -Icon), $ob, [Drawing.RectangleF]::new($cx, $cy + 1, $cd, $cd), $sf); $ob.Dispose(); $sf.Dispose()
                }
            })
            $dlg.Controls.Add($card)
        }
        $dlg.ResumeLayout(); $dlg.Invalidate($true)
    }
    & $build
    [void]$dlg.ShowDialog($owner)
}

# ======================= main window =======================

# -Tray: start hidden in the system tray (autostart). The window then only hides on Esc or X; Afsluiten in the tray menu quits.
function Show-DevGui([switch]$Tray) {
    $hidden = [bool]$Tray
    # Sharp text on scaled monitors: draw at the monitor's own DPI (Show-DevGuiOnce scales everything with $script:Zoom).
    if (-not $script:DpiModeSet) { [void][Windows.Forms.Application]::SetHighDpiMode('PerMonitorV2'); $script:DpiModeSet = $true }
    try {
        do { $again = Show-DevGuiOnce -Hidden:$hidden | Select-Object -Last 1; $hidden = $false } while ($again)   # $false | 'picker' | 'editor'
    } finally { Close-DevNotes; Unregister-DevNotesHotkey; Remove-DevTray }
}

function Show-DevGuiOnce([switch]$Hidden) {
    [Windows.Forms.Application]::EnableVisualStyles()
    if (-not ('DevWin' -as [type])) {
        Add-Type -Namespace '' -Name DevWin -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ReleaseCapture();
[DllImport("user32.dll")] public static extern int SendMessage(IntPtr h, int msg, int wp, int lp);
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
public struct PT { public int X; public int Y; }
[DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(PT pt, uint flags);
[DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr mon, int type, out uint dpiX, out uint dpiY);
'@
    }

    # --- settings and theme ---
    $settingsFile = Join-Path $script:StateDir 'window.json'
    $saved = if (Test-Path $settingsFile) { Get-Content $settingsFile -Raw | ConvertFrom-Json } else { $null }
    $script:Themes = Get-KmThemes
    $script:Cfg = @{ X = $saved.X; Y = $saved.Y; Expanded = @($saved.Expanded | Where-Object { $_ })
                     Theme = $(if ($saved.Theme -and ($script:Themes.Key -contains $saved.Theme)) { $saved.Theme } else { 'keukenmagazijn-light' })
                     TextSize = $(if ($saved.TextSize -in 'klein', 'normaal', 'groot') { $saved.TextSize } else { 'normaal' })
                     Autostart = $saved.Autostart; Tab = "$($saved.Tab)"; SshHost = $(if ($saved.SshHost -eq 'wsl') { 'wsl' } else { 'win' }) }
    # Start with Windows by default (exe only); the tray menu turns it off and that choice is kept.
    # The setting wins over the shortcut: it is rewritten on every start so it follows a moved exe.
    if ($env:DEVMENU_EXE -and $script:Cfg.Autostart -ne $false) { Set-DevAutostart $true; $script:Cfg.Autostart = $true }
    if ($env:DEVMENU_EXE) { Remove-Item "$($env:DEVMENU_EXE).old" -ErrorAction SilentlyContinue }   # left by an update
    # Zoom = text size x DPI of the monitor the window opens on (the saved position, else the primary screen).
    $pt = [DevWin+PT]::new()
    if ($null -ne $script:Cfg.X) { $pt.X = $script:Cfg.X + 40; $pt.Y = $script:Cfg.Y + 20 }
    else { $c = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea; $pt.X = $c.X + $c.Width / 2; $pt.Y = $c.Y + $c.Height / 2 }
    [uint32]$dpiX = 0; [uint32]$dpiY = 0
    $script:Dpi = if ([DevWin]::GetDpiForMonitor([DevWin]::MonitorFromPoint($pt, 2), 0, [ref]$dpiX, [ref]$dpiY) -eq 0 -and $dpiX) { $dpiX / 96.0 } else { 1.0 }
    $script:Zoom = $script:TextSizes[$script:Cfg.TextSize] * $script:Dpi
    $families = [Drawing.Text.InstalledFontCollection]::new().Families.Name
    $script:FontName = if ($families -contains 'Inter') { 'Inter' } else { 'Segoe UI' }
    $script:IconFont = if ($families -contains 'Segoe Fluent Icons') { 'Segoe Fluent Icons' } else { 'Segoe MDL2 Assets' }
    $script:FontCache = @{}
    $script:Themed = [Collections.Generic.List[object]]::new()
    $script:Tips = [Windows.Forms.ToolTip]::new()
    $script:Pal = @{}
    $setPalette = {
        param([string]$Key)
        $th = $script:Themes | Where-Object Key -eq $Key
        $script:Pal.Clear(); foreach ($k in $th.T.Keys) { $script:Pal[$k] = $th.T[$k] }
        $script:Pal.Vice = $Key -eq 'vice-city'; $script:Pal.Dark = $th.Mode -eq 'dark'
        $script:Pal.Chart = @(1..8 | ForEach-Object { $th.T["chart-$_"] })
    }
    & $setPalette $script:Cfg.Theme
    Initialize-DevTray
    $z = $script:Zoom
    $sz = { param($n) [int]($n * $script:Zoom) }

    $projects = @(Get-DevProjects)
    $W = & $sz 1060; $RowH = & $sz 60; $LogH = & $sz 210; $Shadow = 8
    $form = [Windows.Forms.Form]@{ Text = 'Devmenu'; FormBorderStyle = 'None'; Width = $W; Height = 600; StartPosition = 'CenterScreen'
                                   Font = (Get-KmFont 9 -Control); KeyPreview = $true; ShowInTaskbar = $true; AutoScaleMode = 'None' }
    Set-DoubleBuffer $form
    Register-KmColor $form 'BackColor' 'bg'
    $state = @{ Cards = @{}; Status = @{}; Prev = @{}; Hist = @{}; MemHist = @{}; Pending = @{}; Expanded = @{}; Offsets = @{}; Job = $null; Handle = $null; Rebuild = $false; Quit = $false; StartedAt = @{}; Switching = @{}; Tab = ''; TabGroup = $null; DpiMoved = $false; Moving = $false
                Work = @{}; WorkJob = $null; WorkHandle = $null; WorkAt = [datetime]::MinValue; TicketsAt = [datetime]::MinValue }
    $editors = Get-DevEditors
    $drag = { if ($_.Button -eq 'Left') { [void][DevWin]::ReleaseCapture(); [void][DevWin]::SendMessage($form.Handle, 0xA1, 2, 0) } }

    $form.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $r = $form.ClientRectangle
        if ($P.Vice) {
            # Vice City extra: pastel sunset as page background.
            $b = [Drawing.Drawing2D.LinearGradientBrush]::new($r, [Drawing.Color]::Black, [Drawing.Color]::Black, 90)
            $cb = [Drawing.Drawing2D.ColorBlend]::new(4)
            $cb.Colors = @('#e3e0fa', '#efdcf3', '#f9dde9', '#fde5d3' | ForEach-Object { [Drawing.ColorTranslator]::FromHtml($_) })
            $cb.Positions = @(0.0, 0.3, 0.62, 1.0); $b.InterpolationColors = $cb
            $g.FillRectangle($b, $r); $b.Dispose()
        }
        $pen = [Drawing.Pen]::new($P['border']); $g.DrawRectangle($pen, 0, 0, $r.Width - 1, $r.Height - 1); $pen.Dispose()
    })

    # ---------------- header ----------------
    $header = [Windows.Forms.Panel]@{ Dock = 'Top'; Height = (& $sz 76); BackColor = [Drawing.Color]::Transparent }
    Set-DoubleBuffer $header
    $header.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $w = $header.Width; $h = $header.Height; $z = $script:Zoom
        $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
        if ($P.Vice) {
            # Vice City extra: pastel gradient top bar with a palette stripe underneath.
            $b = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.Point]::new(0, 0), [Drawing.Point]::new($w, 0), [Drawing.Color]::Black, [Drawing.Color]::Black)
            $cb = [Drawing.Drawing2D.ColorBlend]::new(3)
            $cb.Colors = @([Drawing.Color]::FromArgb(230, 236, 230, 251), [Drawing.Color]::FromArgb(230, 251, 224, 236), [Drawing.Color]::FromArgb(230, 253, 233, 218))
            $cb.Positions = @(0.0, 0.5, 1.0); $b.InterpolationColors = $cb
            $g.FillRectangle($b, 1, 1, $w - 2, $h - 1); $b.Dispose()
            $band = Get-ViceBand 0 $w; $g.FillRectangle($band, 1, $h - 3, $w - 2, 3); $band.Dispose()
            $tb = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.PointF]::new(20 * $z, 0), [Drawing.PointF]::new(130 * $z, 0),
                [Drawing.ColorTranslator]::FromHtml('#6a3fb5'), [Drawing.ColorTranslator]::FromHtml('#c8186f'))
        } else {
            $pen = [Drawing.Pen]::new($P['border']); $g.DrawLine($pen, 1, $h - 1, $w - 2, $h - 1); $pen.Dispose()
            $tb = [Drawing.SolidBrush]::new($P['text'])
        }
        $g.DrawString('Devmenu', (Get-KmFont 15 'Bold'), $tb, 20 * $z, 14 * $z); $tb.Dispose()
    })
    $subtitle = New-KmLabel 'Lokale dev-omgevingen starten' (& $sz 23) (& $sz 46) 8.5 'text-muted'
    # Version next to the title; a click checks for updates now (handled by the update block below).
    $verX = (& $sz 20) + [Windows.Forms.TextRenderer]::MeasureText('Devmenu', (Get-KmFont 15 'Bold')).Width
    $verLbl = New-KmLabel $(if ($env:DEVMENU_VERSION) { $env:DEVMENU_VERSION } else { 'dev' }) $verX (& $sz 22) 8.5 'text-muted'
    $verLbl.Cursor = 'Hand'; $script:Tips.SetToolTip($verLbl, 'Klik om op updates te controleren')
    $verLbl.Add_Click({ & $checkUpdate })
    $dockerLbl = New-KmLabel 'Docker' ($W - (& $sz 462)) (& $sz 30) 8.5 'text-muted'
    $dockerLbl.Cursor = 'Hand'
    $dockerLbl.Add_Click({ Show-DevDockerOverview $form; & $clearHover })
    $vmLbl = New-KmLabel '' ($W - (& $sz 360)) (& $sz 30) 8.5 'text-muted'
    $themeBtn = New-KmButton '' ([string][char]0xE790) 'icon' { & $openPicker } 'Thema en tekstgrootte'
    $themeBtn.Location = [Drawing.Point]::new($W - (& $sz 96), (& $sz 20))
    $editBtn = New-KmButton '' ([string][char]0xE70F) 'icon' { & $openEditor } 'Projecten bewerken'
    $editBtn.Location = [Drawing.Point]::new($W - (& $sz 140), (& $sz 20))
    $closeBtn = New-KmButton '' ([string][char]0xE711) 'icon' { & $hideWindow } 'Verbergen naar het systeemvak (Esc)'
    $closeBtn.Location = [Drawing.Point]::new($W - (& $sz 52), (& $sz 20))
    $searchBtn = New-KmButton '' ([string][char]0xE721) 'icon' { if ($search.Parent.Visible) { & $closeSearch } else { & $openSearch } } 'Zoeken (/ of Ctrl+K)'
    $searchBtn.Location = [Drawing.Point]::new($W - (& $sz 184), (& $sz 20))
    $notesBtn = New-KmButton '' ([string][char]0xE70B) 'icon' { Show-DevNotes } 'Notities (Ctrl+Alt+N: nieuwe notitie)'
    $notesBtn.Location = [Drawing.Point]::new($W - (& $sz 228), (& $sz 20))
    $search = New-KmTextField (& $sz 230) (& $sz 20) (& $sz 260) (& $sz 36)
    $search.Parent.Visible = $false
    $search.Add_TextChanged({ & $applyFilter })
    $header.Controls.AddRange(@($subtitle, $verLbl, $dockerLbl, $vmLbl, $notesBtn, $searchBtn, $editBtn, $themeBtn, $closeBtn, $search.Parent))
    foreach ($c in $header, $subtitle) { $c.Add_MouseDown($drag) }

    $cardW = $W - (& $sz 40) - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth

    # ---------------- group tabs ----------------
    # "Alle" plus a tab per group; a group tab shows its members and a start/stop button for the group.
    $groups = @(Get-DevGroups)
    if ($groups.Key -contains $script:Cfg.Tab) { $state.Tab = $script:Cfg.Tab; $state.TabGroup = $groups | Where-Object Key -eq $state.Tab }
    $labelOf = @{}; foreach ($p in $projects) { $labelOf[$p.Key] = $p.Label }
    $tabs = @(@{ Key = ''; Label = 'Alle'; Count = $projects.Count }) + @($groups | ForEach-Object { @{ Key = $_.Key; Label = $_.Label; Count = @($_.Members).Count } })
    # Layout once (the tabs only change on a rebuild): the width of the bold label keeps tabs from shifting.
    $tx = & $sz 20
    foreach ($t in $tabs) {
        $t.W1 = [Windows.Forms.TextRenderer]::MeasureText($t.Label, (Get-KmFont 9.5 'Bold')).Width
        $t.W = $t.W1 + [Windows.Forms.TextRenderer]::MeasureText("$($t.Count)", (Get-KmFont 8)).Width + (& $sz 6)
        $t.X = $tx; $tx += $t.W + (& $sz 26)
    }
    $tabBar = [Windows.Forms.Panel]@{ Dock = 'Top'; Height = (& $sz 50); BackColor = [Drawing.Color]::Transparent; Visible = $groups.Count -gt 0; Cursor = 'Hand' }
    Set-DoubleBuffer $tabBar
    $tabBar.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $z = $script:Zoom; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
        $h = $this.Height; $cf = Get-KmFont 8
        $tb = [Drawing.SolidBrush]::new($P['text']); $mb = [Drawing.SolidBrush]::new($P['text-muted'])
        foreach ($t in $tabs) {
            $active = $t.Key -eq $state.Tab
            $g.DrawString($t.Label, (Get-KmFont 9.5 $(if ($active) { 'Bold' } else { 'Regular' })), $(if ($active) { $tb } else { $mb }), $t.X, 16 * $z)
            $g.DrawString("$($t.Count)", $cf, $mb, $t.X + $t.W1 + 2 * $z, 19 * $z)
            if ($active) { $ab = [Drawing.SolidBrush]::new($P['accent']); $g.FillRectangle($ab, $t.X, $h - 4 * $z, $t.W, 3 * $z); $ab.Dispose() }
        }
        $tb.Dispose(); $mb.Dispose()
        $pen = [Drawing.Pen]::new($P['border']); $g.DrawLine($pen, 20 * $z, $h - 1, $this.Width - 20 * $z, $h - 1); $pen.Dispose()
    })
    $tabBar.Add_MouseClick({
        foreach ($t in $tabs) { if ($_.X -ge $t.X - 8 * $script:Zoom -and $_.X -le $t.X + $t.W + 8 * $script:Zoom) { & $selectTab $t.Key; return } }
    })
    $groupBtn = New-KmButton 'Groep stoppen' ([string][char]0xE768) 'secondary' { & $groupAction $state.TabGroup }
    $groupBtn.Location = [Drawing.Point]::new((& $sz 20) + $cardW - $groupBtn.Width, (& $sz 8)); $groupBtn.Visible = $false
    $tabBar.Controls.Add($groupBtn)
    # ---------------- footer ----------------
    $footer = [Windows.Forms.Panel]@{ Dock = 'Bottom'; Height = (& $sz 66); BackColor = [Drawing.Color]::Transparent }
    Set-DoubleBuffer $footer
    $footer.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $w = $footer.Width; $h = $footer.Height
        $g.SmoothingMode = 'AntiAlias'
        if ($P.Vice) {
            # Vice City extra: skyline with palms and water along the bottom edge.
            $s = $h / 105.0
            $wb = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(128, 154, 111, 201))
            $g.FillRectangle($wb, 1, $h - 24 * $s, $w - 2, 24 * $s - 1); $wb.Dispose()
            Draw-ViceSkyline $g (($w - 260 * $s) / 2) ($h - 150 * $s) $s
        }
        $pen = [Drawing.Pen]::new($P['border']); $g.DrawLine($pen, 20 * $script:Zoom, 0, $w - 20 * $script:Zoom, 0); $pen.Dispose()
    })
    $footer.Add_MouseDown($drag)
    $sshBtn = New-KmButton 'SSH-servers' ([string][char]0xE756) 'secondary' { & $openSsh } 'Overzicht van je SSH-servers: zoeken, verbinden en verversen uit AWS (Ctrl+Shift+S)'
    $sshBtn.Location = [Drawing.Point]::new((& $sz 20), (& $sz 15))
    $sshLbl = New-KmLabel (Get-SshSyncLast) ($sshBtn.Right + (& $sz 12)) (& $sz 25) 8 'text-muted'
    $stopAll = New-KmButton 'Alles stoppen' ([string][char]0xE71A) 'danger' {
        foreach ($p in $projects) { $s = $state.Status[$p.Key]; if ($s -and $s.Running -and -not $state.Pending[$p.Key]) { & $toggleAction $p.Key } }
    } 'Stopt alle projecten die nu draaien'
    $stopAll.Location = [Drawing.Point]::new((& $sz 20) + $cardW - $stopAll.Width, (& $sz 15))
    $updateBtn = New-KmButton 'Bijwerken naar 0.00.00' ([string][char]0xE896) 'primary' { & $installUpdate } 'Nieuwe versie downloaden en het devmenu herstarten'
    $updateBtn.Location = [Drawing.Point]::new($stopAll.Left - $updateBtn.Width - (& $sz 10), (& $sz 15)); $updateBtn.Visible = $false
    $footer.Controls.AddRange(@($sshBtn, $sshLbl, $updateBtn, $stopAll))

    # ---------------- cards ----------------
    $body = [Windows.Forms.FlowLayoutPanel]@{ Dock = 'Fill'; FlowDirection = 'TopDown'; WrapContents = $false; AutoScroll = $true
                                              Padding = [Windows.Forms.Padding]::new((& $sz 20), (& $sz 14), 0, 0); BackColor = [Drawing.Color]::Transparent }
    Set-DoubleBuffer $body

    $launchAction = {
        param([string]$Key, [bool]$Running)
        Invoke-Launcher $Key $(if ($Running) { 'stop' } else { 'start' }) -Background
        $state.Pending[$Key] = @{ Since = Get-Date; WasRunning = $Running }
        if ($Running) { $state.StartedAt.Remove($Key) } else { $state.StartedAt[$Key] = Get-Date }   # hang check after 60 s
        & $render $Key
    }
    $toggleAction = {
        param([string]$Key)
        if ($state.Pending[$Key] -or $state.Switching[$Key]) { return }
        $running = [bool]($state.Status[$Key] -and $state.Status[$Key].Running)
        if (-not $running) {
            # Ports taken by another project (or an unknown process): ask first.
            $p = $projects | Where-Object Key -eq $Key | Select-Object -First 1
            $form.Cursor = 'WaitCursor'
            try { $f = Format-DevPortConflict $p (Find-DevPortConflicts $p $state.Status) } catch { $f = $null } finally { $form.Cursor = 'Default' }
            if ($f) {
                if (-not (Show-DevPortConflict $form $f)) { return }
                if ($f.Stop.Count -or $f.Kill.Count) { & $switchAction $Key $f; return }
            }
        }
        & $launchAction $Key $running
    }
    # Stops the projects and ends the unknown processes that hold the ports, waits until the ports are free and then starts $Key.
    # Runs in a background runspace; the card shows "starten..." meanwhile.
    $switchAction = {
        param([string]$Key, $F)
        $state.Switching[$Key] = $true
        foreach ($q in $F.Stop) {
            $state.StartedAt.Remove($q.Key)
            if ($state.Status[$q.Key] -and $state.Status[$q.Key].Running) { $state.Pending[$q.Key] = @{ Since = Get-Date; WasRunning = $true } }
            if ($state.Cards[$q.Key]) { & $render $q.Key }
        }
        $state.Pending[$Key] = @{ Since = Get-Date; WasRunning = $false }; & $render $Key
        $ps = [PowerShell]::Create()
        [void]$ps.AddScript({
            param($lib, $keys, $kill, $ports)
            . $lib
            foreach ($k in $keys) { [void](Stop-DevProject (Get-DevProject $k)) }
            Stop-DevPortOwners $kill
            Wait-DevPortsFree $ports 60
        }).AddArgument((Join-Path $script:DevRoot 'devlib.ps1')).AddArgument([string[]]@($F.Stop | ForEach-Object { $_.Key })).AddArgument(@($F.Kill)).AddArgument([int[]]@($F.Ports))
        $sw = @{ Key = $Key; F = $F; Job = $ps; Handle = $ps.BeginInvoke() }
        $timer = [Windows.Forms.Timer]@{ Interval = 500; Tag = $sw }
        $timer.Add_Tick({
            $sw = $this.Tag
            if (-not $sw.Handle.IsCompleted) { return }
            $this.Stop(); $this.Dispose()
            $ok = $false; $err = $null
            try { $ok = [bool](@($sw.Job.EndInvoke($sw.Handle)) | Select-Object -Last 1) } catch { $err = $_.Exception.Message }
            $sw.Job.Dispose()
            $state.Switching.Remove($sw.Key); $state.Pending.Remove($sw.Key)
            if (-not $state.Cards[$sw.Key]) { return }   # window rebuilt meanwhile
            if ($ok) { & $launchAction $sw.Key $false; return }
            & $render $sw.Key
            $p = $projects | Where-Object Key -eq $sw.Key | Select-Object -First 1
            $text = if ($err) { "Stoppen mislukt: $err" } else { "Poort $(Join-DevNl $sw.F.Ports) is na 60 seconden nog in gebruik." }
            [void][Windows.Forms.MessageBox]::Show($form, "$text $($p.Label) is niet gestart.", 'Poort in gebruik', 'OK', 'Warning')
        })
        $timer.Start()
    }
    # A group is "up" when all its members run; the button then stops the group (in reverse order).
    $groupUp = { param($G) $m = @($G.Members); $m.Count -gt 0 -and -not ($m | Where-Object { -not ($state.Status[$_] -and $state.Status[$_].Running) }) }
    $groupAction = {
        param($G)
        $up = & $groupUp $G
        Invoke-Launcher "group:$($G.Key)" $(if ($up) { 'stop' } else { 'start' }) -Background
        foreach ($k in $G.Members) {
            $run = [bool]($state.Status[$k] -and $state.Status[$k].Running)
            if ($run -eq $up -and $state.Cards[$k] -and -not $state.Pending[$k]) { $state.Pending[$k] = @{ Since = Get-Date; WasRunning = $run }; & $render $k }
        }
    }
    # Start/stop button of the group in the current tab.
    $renderGroups = {
        $g = $state.TabGroup
        $groupBtn.Visible = [bool]$g
        if (-not $g) { return }
        $up = & $groupUp $g; $t = $groupBtn.Tag
        $text = if ($up) { 'Groep stoppen' } else { 'Groep starten' }
        if ($t.Text -eq $text -and $t.Group -eq $g.Key) { return }
        $t.Text = $text; $t.Group = $g.Key; $t.Icon = [string][char]$(if ($up) { 0xE71A } else { 0xE768 })
        $names = ($g.Members | ForEach-Object { if ($labelOf[$_]) { $labelOf[$_] } else { $_ } }) -join ', '
        $script:Tips.SetToolTip($groupBtn, $(if ($up) { "Stopt in omgekeerde volgorde: $names" } else { "Start op volgorde, telkens tot de hoofdpoort luistert: $names" }))
        $groupBtn.Invalidate()
    }
    $toggleLog = {
        param([string]$Key)
        $card = $state.Cards[$Key]
        $state.Expanded[$Key] = -not $state.Expanded[$Key]
        if ($state.Expanded[$Key]) {
            $card.LogBox.Clear(); $state.Offsets[$Key] = 0L
            if (-not (Test-Path (Get-DevLogPath $Key))) { $card.LogBox.Text = 'Nog geen log: dit project is (nog) niet via het devmenu gestart.' }
        }
        $card.LogBox.Visible = $state.Expanded[$Key]
        $card.Panel.Height = $RowH + $Shadow + $(if ($state.Expanded[$Key]) { $LogH } else { 0 })
        $card.Expand.Tag.Icon = [string][char]$(if ($state.Expanded[$Key]) { 0xE70D } else { 0xE76C })
        $card.Expand.Invalidate()
        & $relayout
    }

    $confirmClean = {
        param([string]$Key)
        $p = Get-DevProject $Key
        $targets = @($state.Work[$Key].Dotnet)   # found in the background; Invoke-DevClean checks again before deleting
        $list = if ($targets.Count) { ($targets | ForEach-Object { "  $_" }) -join "`n" } else { '  (geen bin/obj-mappen gevonden)' }
        $text = "$($p.Label) stoppen, de .NET build-server afsluiten, deze mappen verwijderen en opnieuw starten?`n`n$list"
        if ([Windows.Forms.MessageBox]::Show($form, $text, 'Clean & herstart', 'YesNo', 'Question', 'Button2') -eq 'Yes') { Invoke-Launcher $Key 'clean' -Background }
    }

    $i = 0
    foreach ($p in $projects) {
        $key = $p.Key
        $panel = [Windows.Forms.Panel]@{ Size = [Drawing.Size]::new($cardW, $RowH + $Shadow); BackColor = [Drawing.Color]::Transparent; Margin = [Windows.Forms.Padding]::new(0, 0, 0, (& $sz 4)) }
        Set-DoubleBuffer $panel
        $panel.Tag = @{ Key = $key; Index = $i; Hover = $false; Match = $true }
        $panel.Add_Paint({
            $P = $script:Pal; $g = $_.Graphics; $t = $this.Tag; $z = $script:Zoom
            $g.SmoothingMode = 'AntiAlias'
            $w = $this.Width - 2; $h = $this.Height - $Shadow; $rad = 16 * $z
            $running = $state.Status[$t.Key] -and $state.Status[$t.Key].Running
            Add-KmShadow $g 1 0 $w $h $rad $(if ($P.Vice) { 'vice' } elseif ($t.Hover) { 'md' } else { 'sm' })
            $path = New-RoundPath 1 0 $w $h $rad
            $fill = if ($P.Vice) { Get-Alpha $P['surface'] 230 } elseif ($t.Hover) { $P['hover'] } else { $P['surface'] }
            $br = [Drawing.SolidBrush]::new($fill); $g.FillPath($br, $path); $br.Dispose()
            if ($P.Vice -and ($running -or $t.Hover)) {
                # Vice City extra: active item in a violet-peach gradient, hover in magenta-violet.
                $ca, $cb2 = if ($running) { [Drawing.Color]::FromArgb(40, 106, 63, 181), [Drawing.Color]::FromArgb(60, 255, 179, 107) } else { [Drawing.Color]::FromArgb(46, 232, 69, 143), [Drawing.Color]::FromArgb(36, 143, 126, 230) }
                $gb = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.PointF]::new(0, 0), [Drawing.PointF]::new($w, 0), $ca, $cb2)
                $hh = [Math]::Min($h, $RowH); $hp = New-RoundPath 1 0 $w $hh $rad; $g.FillPath($gb, $hp); $gb.Dispose(); $hp.Dispose()
            }
            $pen = [Drawing.Pen]::new($P['border']); $g.DrawPath($pen, $path); $pen.Dispose()
            # Left stripe in the fixed chart colour order.
            $g.SetClip($path); $sb = [Drawing.SolidBrush]::new($P.Chart[$t.Index % 8]); $g.FillRectangle($sb, 1, 0, 5 * $z, $h); $sb.Dispose(); $g.ResetClip()
            $path.Dispose()
        })
        $logBox = [Windows.Forms.TextBox]@{ Multiline = $true; ReadOnly = $true; ScrollBars = 'None'; WordWrap = $true; BorderStyle = 'None'; Visible = $false
                                            Font = (Get-KmFont 8.5 -Mono -Control); Location = [Drawing.Point]::new((& $sz 18), $RowH); Size = [Drawing.Size]::new($cardW - (& $sz 32), $LogH - (& $sz 12)) }
        Register-KmColor $logBox 'BackColor' 'bg'; Register-KmColor $logBox 'ForeColor' 'text'

        $portTxt = if ($p.Ports.Count) { ':' + ($p.Ports -join ' :') } else { ($p.Url -replace '^https?://', '') }
        $nameL = New-KmLabel $p.Label (& $sz 20) (& $sz 10) 10 'text' 'Bold'
        $subL = New-KmLabel "$(Split-Path $p.Dir -Leaf) $([char]0xB7) $($p.Start -join ' ; ') $([char]0xB7) $portTxt" (& $sz 21) (& $sz 33) 8 'text-muted'
        $script:Tips.SetToolTip($nameL, "$($p.Desc)`n$($p.Dir)"); $script:Tips.SetToolTip($subL, "$($p.Desc)`n$($p.Dir)")

        $r = $cardW - (& $sz 10)
        $expand = New-KmButton '' ([string][char]0xE76C) 'icon' { & $toggleLog $args[0].Tag.Key } 'Log tonen'
        $expand.Location = [Drawing.Point]::new($r - $expand.Width, (& $sz 12)); $expand.Tag.Key = $key
        $badge = [Windows.Forms.Panel]@{ Size = [Drawing.Size]::new((& $sz 28), (& $sz 28)); Location = [Drawing.Point]::new($r - (& $sz 76), (& $sz 16)); BackColor = [Drawing.Color]::Transparent; Cursor = 'Hand' }
        Set-DoubleBuffer $badge
        $badge.Tag = @{ Key = $key; Text = "$(if ($i -lt 9) { $i + 1 })" }
        $badge.Add_Paint({
            if (-not $this.Tag.Text) { return }
            $P = $script:Pal; $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
            $pp = New-RoundPath 0 0 ($this.Width - 1) ($this.Height - 1) (8 * $script:Zoom); $b = [Drawing.SolidBrush]::new($P['subtle']); $g.FillPath($b, $pp); $b.Dispose(); $pp.Dispose()
            $sf = [Drawing.StringFormat]::new(); $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
            $tb = [Drawing.SolidBrush]::new($P['text']); $g.DrawString($this.Tag.Text, (Get-KmFont 9 'Bold'), $tb, [Drawing.RectangleF]::new(0, 1, $this.Width, $this.Height), $sf); $tb.Dispose(); $sf.Dispose()
        })
        $badge.Add_Click({ & $toggleAction $this.Tag.Key })
        if ($i -lt 9) { $script:Tips.SetToolTip($badge, "Toets $($i + 1): start/stop") }

        # Status: shape + colour (filled = running, half = partial/port busy, ring = off).
        $dot = [Windows.Forms.Panel]@{ Size = [Drawing.Size]::new((& $sz 18), (& $sz 18)); Location = [Drawing.Point]::new($r - (& $sz 102), (& $sz 21)); BackColor = [Drawing.Color]::Transparent }
        Set-DoubleBuffer $dot
        $dot.Tag = @{ State = 'down'; Running = $false }
        $dot.Add_Paint({
            $P = $script:Pal; $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'; $t = $this.Tag
            $d = 9 * $script:Zoom; $x = ($this.Width - $d) / 2; $y = ($this.Height - $d) / 2
            if ($t.Running -and $t.State -eq 'up') {
                if ($P.Vice) {
                    # Vice City extra: glowing lamp.
                    foreach ($gl in @(@(8, 40), @(5, 70), @(3, 110))) { $gb = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb($gl[1], 232, 69, 143)); $g.FillEllipse($gb, $x - $gl[0] / 2, $y - $gl[0] / 2, $d + $gl[0], $d + $gl[0]); $gb.Dispose() }
                }
                $b = [Drawing.SolidBrush]::new($P['success']); $g.FillEllipse($b, $x, $y, $d, $d); $b.Dispose()
            } elseif ($t.State -eq 'partial') {
                $pen = [Drawing.Pen]::new($P['warning'], 1.6); $g.DrawEllipse($pen, $x, $y, $d, $d); $pen.Dispose()
                $b = [Drawing.SolidBrush]::new($P['warning']); $g.FillPie($b, $x, $y, $d, $d, 90, 180); $b.Dispose()
            } else {
                $pen = [Drawing.Pen]::new($P['text-muted'], 1.6); $g.DrawEllipse($pen, $x + 0.5, $y + 0.5, $d - 1, $d - 1); $pen.Dispose()
            }
        })

        $action = New-KmButton 'starten...' ([string][char]0xE768) 'ghost' { & $toggleAction $args[0].Tag.Key }
        $action.Tag.Key = $key
        $action.Width = & $sz 86; $action.Location = [Drawing.Point]::new($r - (& $sz 196), (& $sz 16))
        $open = New-KmButton '' ([string][char]0xE8A7) 'icon' { Open-DevUrl $args[0].Tag.Url } $p.Url
        $open.Tag.Url = $p.Url; $open.Visible = $false
        $open.Location = [Drawing.Point]::new($r - (& $sz 240), (& $sz 12))
        $private = New-KmButton '' ([string][char]0xED1A) 'icon' { Open-DevPrivate $args[0].Tag.Url } 'Openen in een privévenster (incognito)'
        $private.Tag.Url = $p.Url; $private.Visible = $false
        $private.Location = [Drawing.Point]::new($r - (& $sz 280), (& $sz 12))
        $spark = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new($r - (& $sz 390), (& $sz 13)); Size = [Drawing.Size]::new((& $sz 96), (& $sz 16)); BackColor = [Drawing.Color]::Transparent; Visible = $false; Tag = $key }
        Set-DoubleBuffer $spark
        $stats = [KmLabel]@{ Location = [Drawing.Point]::new($r - (& $sz 440), (& $sz 33)); Size = [Drawing.Size]::new((& $sz 146), (& $sz 18)); TextAlign = 'MiddleRight'
                                         Font = (Get-KmFont 8 -Control); BackColor = [Drawing.Color]::Transparent; Visible = $false }
        Register-KmColor $stats 'ForeColor' 'text-muted'
        $script:Tips.SetToolTip($spark, 'CPU (eerste kleur) en geheugen (tweede kleur) van de laatste 30 metingen, elk op een eigen schaal. De cijfers staan eronder.')
        $spark.Add_Paint({
            $P = $script:Pal; $h = $state.Hist[$this.Tag]; $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'
            $lp = [Drawing.Pen]::new($P['border']); $g.DrawLine($lp, 0, $this.Height - 1, $this.Width, $this.Height - 1); $lp.Dispose()
            # RAM (second chart colour) under CPU (first), each scaled to its own maximum.
            foreach ($line in @(@($state.MemHist[$this.Tag], 100MB, 1), @($h, 5.0, 0))) {
                $v = $line[0]; if (-not $v -or $v.Count -lt 2) { continue }
                $max = [Math]::Max($line[1], [double]($v | Measure-Object -Maximum).Maximum * 1.15); $step = $this.Width / 29
                $pts = for ($j = 0; $j -lt $v.Count; $j++) { [Drawing.PointF]::new($this.Width - ($v.Count - 1 - $j) * $step, ($this.Height - 2) - ($v[$j] / $max) * ($this.Height - 3)) }
                $pen = [Drawing.Pen]::new($P.Chart[$line[2]], 1.5); $g.DrawLines($pen, [Drawing.PointF[]]$pts); $pen.Dispose()
            }
        })

        # Right-click menu: links, folder, log file, editors, git and clean.
        $menu = [Windows.Forms.ContextMenuStrip]@{ ShowImageMargin = $false }
        $add = { param($text, $target) $it = $menu.Items.Add($text); $it.Tag = $target; $it.Add_Click({ Open-DevUrl $this.Tag }) }
        $addCmd = { param($text, [scriptblock]$do) $it = $menu.Items.Add($text); $it.Tag = @{ Key = $key; Do = $do }; $it.Add_Click({ & $this.Tag.Do $this.Tag.Key }); $it }
        & $add "Openen  $($p.Url)" $p.Url
        if ($p.Url) { [void](& $addCmd 'Openen in privévenster' { param($k) Open-DevPrivate (Get-DevProject $k).Url }) }
        foreach ($l in ($p.Links.GetEnumerator() | Sort-Object Name)) { & $add "$($l.Name)  $($l.Value)" $l.Value }
        [void]$menu.Items.Add('-')
        & $add 'Map openen' (Get-DevHostPath $p)
        & $add 'Logbestand openen' (Get-DevLogPath $key)
        if ($editors.Code) { [void](& $addCmd 'Openen in VS Code' { param($k) Open-DevEditor (Get-DevProject $k) 'code' }) }
        [void](& $addCmd 'Notities' { param($k) Show-DevNotes $k })
        [void](& $addCmd 'Nieuwe notitie' { param($k) Show-DevNotes $k -New })
        if ($editors.Rider -and $p.Host -eq 'win') { [void](& $addCmd 'Openen in Rider' { param($k) Open-DevEditor (Get-DevProject $k) 'rider' }) }
        if ($groups.Count) {
            # Put the project in a group or take it out; saves right away and rebuilds the popup.
            $sub = [Windows.Forms.ToolStripMenuItem]::new('Groepen')
            foreach ($g in $groups) {
                $it = [Windows.Forms.ToolStripMenuItem]::new($g.Label); $it.Checked = $key -in $g.Members; $it.Tag = @{ Key = $key; Group = $g.Key }
                $it.Add_Click({ & $setGroup $this.Tag.Key $this.Tag.Group (-not $this.Checked) }); [void]$sub.DropDownItems.Add($it)
            }
            [void]$menu.Items.Add($sub)
        }
        [void]$menu.Items.Add('-')
        $gitItems = @(
            (& $addCmd 'Git: fetch' { param($k) Invoke-Launcher $k 'fetch' -Background; & $refreshWorkSoon })
            (& $addCmd 'Git: pull (alleen fast-forward)' { param($k) Invoke-Launcher $k 'pull' -Background; & $refreshWorkSoon })
        )
        $cleanItem = & $addCmd 'Clean && herstart (.NET)' { param($k) & $confirmClean $k }
        # Git and clean only show where they apply (known after the first background round).
        $menu.Tag = @{ Key = $key; Git = $gitItems; Clean = $cleanItem }
        $menu.Add_Opening({ $w = $state.Work[$this.Tag.Key]; foreach ($it in $this.Tag.Git) { $it.Enabled = [bool]($w -and $w.Git) }; $this.Tag.Clean.Visible = [bool]($w -and $null -ne $w.Dotnet) })

        # Git status and ticket badge on the name line.
        $gitL = New-KmLabel '' 0 (& $sz 13) 8 'text-muted'; $gitL.Visible = $false
        $tickets = New-KmButton '0 tickets' ([string][char]0xE8FD) 'ghost' { Open-DevTickets (Get-DevProject $args[0].Tag.Key) } 'Open tickets (storybloq): opent claude /tickets in een terminal'
        $tickets.Tag.Key = $key; $tickets.Visible = $false; $tickets.Height = & $sz 24; $tickets.Top = & $sz 8
        $notes = New-KmButton '0 notities' ([string][char]0xE70B) 'ghost' { Show-DevNotes $args[0].Tag.Key } 'Notities van dit project'
        $notes.Tag.Key = $key; $notes.Visible = $false; $notes.Height = & $sz 24; $notes.Top = & $sz 8

        $hoverOn = { $c = $this; while ($c -and -not ($c.Tag -is [hashtable] -and $c.Tag.ContainsKey('Index'))) { $c = $c.Parent }; if ($c -and -not $c.Tag.Hover) { $c.Tag.Hover = $true; $c.Invalidate($true) } }
        $hoverOff = {
            $c = $this; while ($c -and -not ($c.Tag -is [hashtable] -and $c.Tag.ContainsKey('Index'))) { $c = $c.Parent }
            if ($c -and -not $c.ClientRectangle.Contains($c.PointToClient([Windows.Forms.Control]::MousePosition))) { $c.Tag.Hover = $false; $c.Invalidate($true) }
        }
        $nameL.Tag = $key; $subL.Tag = $key
        foreach ($c in $panel, $nameL, $subL) {
            $c.ContextMenuStrip = $menu
            $c.Add_DoubleClick({ & $toggleLog $(if ($this.Tag -is [hashtable]) { $this.Tag.Key } else { $this.Tag }) })
        }
        foreach ($c in $panel, $nameL, $subL, $expand, $badge, $dot, $action, $open, $private, $spark, $stats, $gitL, $tickets, $notes) { $c.Add_MouseEnter($hoverOn); $c.Add_MouseLeave($hoverOff) }

        $panel.Controls.AddRange(@($nameL, $subL, $expand, $badge, $dot, $action, $open, $private, $spark, $stats, $gitL, $tickets, $notes, $logBox))
        $body.Controls.Add($panel)
        $state.Cards[$key] = @{ Panel = $panel; Dot = $dot; Action = $action; Open = $open; Private = $private; Spark = $spark; Stats = $stats; LogBox = $logBox; Expand = $expand; Name = $nameL; Git = $gitL; Tickets = $tickets; Notes = $notes }
        $state.Hist[$key] = [Collections.Generic.List[double]]::new(); $state.MemHist[$key] = [Collections.Generic.List[double]]::new()
        $i++
    }

    # ---------------- websites ----------------
    # External sites (sites.psd1, devsites.ps1) below the cards. The poll state lives in script scope, so a rebuild keeps it.
    $reloadSites = {
        $m = $script:SiteMon
        try { $m.Sites = @(Get-DevSites); $m.Error = $null } catch { $m.Sites = @(); $m.Error = 'sites.psd1 is ongeldig' }
        $old = $m.Entries; $m.Entries = @{}
        foreach ($s in $m.Sites) { $e = $old[$s.Name]; $m.Entries[$s.Name] = if ($e -and $e.Url -eq $s.Url) { $e } else { @{ Url = $s.Url } } }
    }
    if (-not $script:SiteMon) { $script:SiteMon = @{ Sites = @(); Entries = @{}; Job = $null; Handle = $null; Error = $null }; & $reloadSites }
    $siteHeadH = & $sz 46; $siteRowH = & $sz 34
    $sitesPanel = [Windows.Forms.Panel]@{ Width = $cardW; BackColor = [Drawing.Color]::Transparent; Margin = [Windows.Forms.Padding]::new(0, (& $sz 10), 0, (& $sz 4)) }
    Set-DoubleBuffer $sitesPanel
    $sitesPanel.Tag = @{ Match = $true; Rows = @(); Hover = -1 }
    $sitesPanel.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $z = $script:Zoom; $t = $this.Tag; $m = $script:SiteMon
        $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
        $w = $this.Width - 2; $h = $this.Height - $Shadow; $rad = 16 * $z
        Add-KmShadow $g 1 0 $w $h $rad $(if ($P.Vice) { 'vice' } else { 'sm' })
        $path = New-RoundPath 1 0 $w $h $rad
        $br = [Drawing.SolidBrush]::new($(if ($P.Vice) { Get-Alpha $P['surface'] 230 } else { $P['surface'] })); $g.FillPath($br, $path); $br.Dispose()
        $pen = [Drawing.Pen]::new($P['border']); $g.DrawPath($pen, $path); $pen.Dispose(); $path.Dispose()
        $tb = [Drawing.SolidBrush]::new($P['text']); $mb = [Drawing.SolidBrush]::new($P['text-muted'])
        $hf = Get-KmFont 10 'Bold'
        $g.DrawString('Websites', $hf, $tb, 20 * $z, 13 * $z)
        $up = @($m.Sites | Where-Object { $m.Entries[$_.Name].State -eq 'up' }).Count
        $sum = if ($m.Error) { $m.Error } elseif ($m.Sites.Count) { "$up/$($m.Sites.Count) online" } else { '' }
        $g.DrawString($sum, (Get-KmFont 8), $mb, 26 * $z + [Windows.Forms.TextRenderer]::MeasureText('Websites', $hf).Width, 16 * $z)
        $sf = [Drawing.StringFormat]::new(); $sf.LineAlignment = 'Center'; $sf.Trimming = 'EllipsisCharacter'; $sf.FormatFlags = 'NoWrap'
        $rf = [Drawing.StringFormat]::new($sf); $rf.Alignment = 'Far'
        if (-not $t.Rows.Count) {
            $msg = if ($m.Sites.Count) { 'Geen website past bij je zoekterm.' } else { 'Nog geen websites. Klik op het potlood om er een toe te voegen.' }
            $g.DrawString($msg, (Get-KmFont 8.5), $mb, [Drawing.RectangleF]::new(20 * $z, $siteHeadH, $w - 40 * $z, $siteRowH), $sf)
        }
        $nameF = Get-KmFont 9 'Bold'; $f = Get-KmFont 8.5
        for ($j = 0; $j -lt $t.Rows.Count; $j++) {
            $s = $t.Rows[$j]; $e = $m.Entries[$s.Name]; $y = $siteHeadH + $j * $siteRowH
            if ($j -eq $t.Hover) { $hp = New-RoundPath (10 * $z) $y ($w - 20 * $z) ($siteRowH - 2 * $z) (8 * $z); $hb = [Drawing.SolidBrush]::new($P['subtle']); $g.FillPath($hb, $hp); $hb.Dispose(); $hp.Dispose() }
            $st = if ($e.State) { $e.State } else { 'wait' }
            # Status: shape + colour + text (filled = online, half = warning, filled red = offline, ring = not checked yet).
            $d = 9 * $z; $dx = 22 * $z; $dy = $y + ($siteRowH - $d) / 2 - 1
            switch ($st) {
                'up'   { $b = [Drawing.SolidBrush]::new($P['success']); $g.FillEllipse($b, $dx, $dy, $d, $d); $b.Dispose() }
                'warn' { $pn = [Drawing.Pen]::new($P['warning'], 1.6); $g.DrawEllipse($pn, $dx, $dy, $d, $d); $pn.Dispose(); $b = [Drawing.SolidBrush]::new($P['warning']); $g.FillPie($b, $dx, $dy, $d, $d, 90, 180); $b.Dispose() }
                'down' { $b = [Drawing.SolidBrush]::new($P['danger']); $g.FillEllipse($b, $dx, $dy, $d, $d); $b.Dispose() }
                default { $pn = [Drawing.Pen]::new($P['text-muted'], 1.6); $g.DrawEllipse($pn, $dx + 0.5, $dy + 0.5, $d - 1, $d - 1); $pn.Dispose() }
            }
            $lb = [Drawing.SolidBrush]::new($P[$script:SiteLook[$st][1]])
            $g.DrawString($script:SiteLook[$st][0], $f, $lb, [Drawing.RectangleF]::new(40 * $z, $y, 110 * $z, $siteRowH), $sf); $lb.Dispose()
            $g.DrawString($s.Name, $nameF, $tb, [Drawing.RectangleF]::new(156 * $z, $y, 220 * $z, $siteRowH), $sf)
            $g.DrawString(($s.Url -replace '^https?://', ''), $f, $mb, [Drawing.RectangleF]::new(384 * $z, $y, $w - 720 * $z, $siteRowH), $sf)
            $detail = Format-DevSiteDetail $e
            if ($st -eq 'down' -and $e.Since) { $detail = "sinds $($e.Since.ToString('HH:mm')) $([char]0xB7) $detail" }
            $g.DrawString($detail, $f, $mb, [Drawing.RectangleF]::new($w - 330 * $z, $y, 310 * $z, $siteRowH), $rf)
        }
        $tb.Dispose(); $mb.Dispose(); $sf.Dispose(); $rf.Dispose()
    })
    $siteAt = { param($Y) $j = [Math]::Floor(($Y - $siteHeadH) / $siteRowH); if ($Y -ge $siteHeadH -and $j -lt $sitesPanel.Tag.Rows.Count) { [int]$j } else { -1 } }
    $sitesPanel.Add_MouseMove({
        $j = & $siteAt $_.Y; $t = $this.Tag
        if ($j -eq $t.Hover) { return }
        $t.Hover = $j; $this.Cursor = $(if ($j -ge 0) { 'Hand' } else { 'Default' })
        $tip = ''
        if ($j -ge 0) {
            $s = $t.Rows[$j]; $e = $script:SiteMon.Entries[$s.Name]
            $tip = "$($s.Url)`n$(Format-DevSiteDetail $e)`nElke $($s.Interval) s gecontroleerd$(if ($e.At) { ", laatst om $($e.At.ToString('HH:mm:ss'))" })`nKlik om te openen"
        }
        $script:Tips.SetToolTip($this, $tip); $this.Invalidate()
    })
    $sitesPanel.Add_MouseLeave({ if ($this.Tag.Hover -ge 0) { $this.Tag.Hover = -1; $this.Invalidate() } })
    $sitesPanel.Add_MouseClick({ $j = & $siteAt $_.Y; if ($_.Button -eq 'Left' -and $j -ge 0) { Open-DevUrl $this.Tag.Rows[$j].Url } })
    $sitesCheck = New-KmButton '' ([string][char]0xE72C) 'icon' { foreach ($e in $script:SiteMon.Entries.Values) { $e.At = $null } } 'Alle websites nu controleren'
    $sitesCheck.Location = [Drawing.Point]::new($cardW - (& $sz 10) - $sitesCheck.Width, (& $sz 6))
    $sitesEdit = New-KmButton '' ([string][char]0xE70F) 'icon' { & $openSites } 'Websites bewerken'
    $sitesEdit.Location = [Drawing.Point]::new($sitesCheck.Left - $sitesEdit.Width - (& $sz 4), (& $sz 6))
    $sitesPanel.Controls.AddRange(@($sitesEdit, $sitesCheck))
    $body.Controls.Add($sitesPanel)
    # Rows matching the search; the section is hidden in a group tab and when the search matches no site.
    $renderSites = {
        param([switch]$NoLayout)   # the caller relayouts itself
        $m = $script:SiteMon; $q = $search.Text.Trim(); $t = $sitesPanel.Tag
        $t.Rows = @($m.Sites | Where-Object { -not $q -or "$($_.Name) $($_.Url)".IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
        $match = -not $state.TabGroup -and ($t.Rows.Count -gt 0 -or -not $q)
        $height = $siteHeadH + [Math]::Max(1, $t.Rows.Count) * $siteRowH + (& $sz 8) + $Shadow
        $changed = $match -ne $t.Match -or $height -ne $sitesPanel.Height
        $t.Match = $match; $sitesPanel.Visible = $match; $sitesPanel.Height = $height; $t.Hover = -1
        $sitesPanel.Invalidate()
        if ($changed -and -not $NoLayout) { & $relayout }
    }
    $openSites = {
        if (-not $form.Visible) { & $showWindow }
        if (Show-DevSitesDialog $form) { & $reloadSites; & $renderSites }
        & $clearHover
    }
    $form.Controls.Add($body); $form.Controls.Add($footer); $form.Controls.Add($tabBar); $form.Controls.Add($header)

    # ---------------- rendering ----------------
    $nl = [Globalization.CultureInfo]::GetCultureInfo('nl-NL')
    $fmtGB = { param($bytes) ($bytes / 1GB).ToString('0.0', $nl) + ' GB' }
    $render = {
        param([string]$Key)
        $card = $state.Cards[$Key]; $s = $state.Status[$Key]; $pend = $state.Pending[$Key]
        $running = [bool]($s -and $s.Running)
        if ($pend) {
            if (($s -and $running -ne $pend.WasRunning) -or ((Get-Date) - $pend.Since).TotalSeconds -gt 90) { $state.Pending.Remove($Key); $pend = $null }
        }
        $a = $card.Action.Tag
        if ($pend) { $a.Text = $(if ($pend.WasRunning) { 'stoppen...' } else { 'starten...' }); $a.Icon = [string][char]0xE895; $a.Token = 'text-muted' }
        elseif ($running) { $a.Text = 'stop'; $a.Icon = [string][char]0xE71A; $a.Token = 'danger-ink' }
        else { $a.Text = 'start'; $a.Icon = [string][char]0xE768; $a.Token = 'success-ink' }
        $card.Action.Invalidate()
        $card.Dot.Tag.State = if ($s) { $s.State } else { 'down' }; $card.Dot.Tag.Running = $running; $card.Dot.Invalidate()
        if ($s) {
            $label = if ($running -and $s.State -eq 'up') { 'Draait' } elseif ($s.State -eq 'partial') { if ($null -ne $s.Http) { 'Reageert niet goed' } else { 'Deels / poort bezet' } } else { 'Uit' }
            $script:Tips.SetToolTip($card.Dot, "$label - $($s.Detail)")
        }
        $card.Open.Visible = $running; $card.Private.Visible = $running -and [bool]$card.Private.Tag.Url
        $hasStats = $running -and $null -ne $s.Mem
        $card.Spark.Visible = $hasStats; $card.Stats.Visible = $hasStats
        if ($hasStats) {
            $h = $state.Hist[$Key]; $cpu = if ($h.Count) { $h[$h.Count - 1] } else { 0 }
            $card.Stats.Text = "CPU $($cpu.ToString('0.0', $nl))% $([char]0xB7) $(& $fmtGB $s.Mem)"; $card.Spark.Invalidate()
        }
        $card.Panel.Invalidate()
    }
    # Git status and tickets on the name line: "main ●3 ↑1 ↓2" (warning colour when something is open).
    $renderWork = {
        param([string]$Key)
        $card = $state.Cards[$Key]; $w = $state.Work[$Key]; $g = $w.Git
        $x = $card.Name.Right + (& $sz 10)
        if ($g) {
            $txt = $g.Branch
            if ($g.Changed) { $txt += " $([char]0x25CF)$($g.Changed)" }
            if ($g.Ahead) { $txt += " $([char]0x2191)$($g.Ahead)" }
            if ($g.Behind) { $txt += " $([char]0x2193)$($g.Behind)" }
            $card.Git.Text = $txt
            $tok = if ($g.Changed -or $g.Ahead -or $g.Behind) { 'warning-ink' } else { 'text-muted' }
            $card.Git.ForeColor = $script:Pal[$tok]
            $up = if ($g.Upstream) { "upstream $($g.Upstream): $($g.Ahead) vooruit, $($g.Behind) achter" } else { 'geen upstream' }
            $script:Tips.SetToolTip($card.Git, "Branch $($g.Branch)`n$($g.Changed) gewijzigd(e) bestand(en)`n$up`n(zonder fetch; rechtsklik voor fetch/pull)")
            $card.Git.Left = $x; $card.Git.Visible = $true
            $x = $card.Git.Right + (& $sz 6)
        } else { $card.Git.Visible = $false }
        if ($w.Tickets) {
            Set-KmButtonText $card.Tickets "$($w.Tickets) ticket$(if ($w.Tickets -ne 1) { 's' })"
            $card.Tickets.Left = $x; $card.Tickets.Visible = $true
            $x = $card.Tickets.Right + (& $sz 4)
        } else { $card.Tickets.Visible = $false }
        $card.LineEnd = $x   # not from .Visible: that reads false while the window is hidden
        & $renderNotes $Key
    }
    # Notes count after git and tickets on the name line.
    $renderNotes = {
        param([string]$Key)
        $card = $state.Cards[$Key]; $n = $script:NoteCounts[$Key]
        if (-not $n) { $card.Notes.Visible = $false; return }
        Set-KmButtonText $card.Notes "$n notitie$(if ($n -ne 1) { 's' })"
        $card.Notes.Left = $(if ($card.LineEnd) { $card.LineEnd } else { $card.Name.Right + (& $sz 10) }); $card.Notes.Visible = $true
    }
    # Next git round in ~10 s, after a fetch or pull had time to finish.
    $refreshWorkSoon = { $state.WorkAt = (Get-Date).AddSeconds(-20) }
    $relayout = {
        $total = $header.Height + $footer.Height + (& $sz 14) + $(if ($groups.Count) { $tabBar.Height } else { 0 })
        foreach ($c in $state.Cards.Values) { if ($c.Panel.Tag.Match) { $total += $c.Panel.Height + $c.Panel.Margin.Bottom } }
        if ($sitesPanel.Tag.Match) { $total += $sitesPanel.Height + $sitesPanel.Margin.Vertical }
        $form.Height = [Math]::Min($total, [Windows.Forms.Screen]::FromControl($form).WorkingArea.Height - 40)
    }

    # ---------------- search ----------------
    # Filters the cards on name, key or git branch. Match is kept in the Tag: Visible is false for all while the window is hidden.
    $applyFilter = {
        $q = $search.Text.Trim()
        $tabG = $state.TabGroup
        $body.SuspendLayout()
        foreach ($p in $projects) {
            $w = $state.Work[$p.Key]
            $hay = "$($p.Label) $($p.Key) $(if ($w -and $w.Git) { $w.Git.Branch })"
            $panel = $state.Cards[$p.Key].Panel
            $panel.Tag.Match = (-not $tabG -or $p.Key -in $tabG.Members) -and (-not $q -or $hay.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0)
            $panel.Visible = $panel.Tag.Match
        }
        & $renderSites -NoLayout
        $body.ResumeLayout(); & $relayout
    }
    $selectTab = { param([string]$Key) $state.Tab = $Key; $state.TabGroup = $groups | Where-Object Key -eq $Key; $tabBar.Invalidate(); & $renderGroups; & $applyFilter }
    $setGroup = {
        param([string]$Key, [string]$Group, [bool]$Member)
        $errs = @(Set-DevProjectGroup $Key $Group $Member)
        if ($errs.Count) { [void][Windows.Forms.MessageBox]::Show($form, ($errs -join "`n"), 'Groepen', 'OK', 'Warning'); return }
        $state.Rebuild = 'editor'; $form.Close()
    }
    $openSearch = { $search.Parent.Visible = $true; [void]$search.Focus() }
    $closeSearch = { $search.Text = ''; $search.Parent.Visible = $false; $form.ActiveControl = $null }

    # ---------------- theme switching ----------------
    $applyTheme = {
        param([string]$Key)
        $script:Cfg.Theme = $Key
        & $setPalette $Key
        foreach ($e in $script:Themed) { $e.Ctl.($e.Prop) = $script:Pal[$e.Token] }
        foreach ($p in $projects) { & $render $p.Key; if ($state.Work[$p.Key]) { & $renderWork $p.Key } }
        $dockerLbl.ForeColor = $script:Pal[$(if ($state.DockerOn) { 'success-ink' } else { 'text-muted' })]
        $form.Invalidate($true)
        Update-DevNotesTheme
    }
    # A modal dialog swallows MouseLeave events: clear any hover state left behind.
    $clearHover = {
        $clear = { param($ctl) foreach ($c in $ctl.Controls) { if ($c.Tag -is [hashtable] -and $c.Tag.ContainsKey('Hover')) { $c.Tag.Hover = $false }; & $clear $c } }
        & $clear $form
        $form.Invalidate($true)
    }
    $openPicker = {
        Show-KmThemePicker $form { param($k) & $applyTheme $k } { param($size) $script:Cfg.TextSize = $size; $state.Rebuild = 'picker'; $form.Close() }
        & $clearHover
    }
    $openSsh = {
        if (-not $form.Visible) { & $showWindow }
        Show-DevSshDialog $form $script:Cfg.SshHost $script:Distro { param($t) $script:Cfg.SshHost = $t; & $saveSettings }
        $sshLbl.Text = Get-SshSyncLast; & $clearHover
    }
    $openEditor = {
        $run = @{}; foreach ($k in $state.Status.Keys) { if ($state.Status[$k].Running) { $run[$k] = $true } }
        $saved = Show-DevProjectEditor $form $run
        if ($saved) { $state.Rebuild = 'editor'; $form.Close() } else { & $clearHover }
    }

    # ---------------- status polling (background runspace) ----------------
    $libPath = Join-Path $PSScriptRoot 'devlib.ps1'
    $push = { param($list, [double]$value) $list.Add($value); if ($list.Count -gt 30) { $list.RemoveAt(0) } }   # 30 samples per card graph
    $statusTimer = [Windows.Forms.Timer]@{ Interval = 300 }
    $statusTimer.Add_Tick({
        if ($state.Handle -and $state.Handle.IsCompleted) {
            try {
                $res = $state.Job.EndInvoke($state.Handle)[0]
                $now = Get-Date
                foreach ($p in $projects) {
                    $s = $res[$p.Key]
                    Update-DevAlerts $state $p $state.Status[$p.Key] $s
                    $state.Status[$p.Key] = $s
                    if ($null -ne $s.Cpu) {
                        $prev = $state.Prev[$p.Key]
                        # Containers report a current share right away; process trees need two samples.
                        $pct = if ($prev) { [Math]::Max(0, ($s.Cpu - $prev.Cpu) / (($now - $prev.At).TotalSeconds * [Environment]::ProcessorCount) * 100) + [double]$s.CpuPct } else { $s.CpuPct }
                        if ($null -ne $pct) { & $push $state.Hist[$p.Key] $pct; & $push $state.MemHist[$p.Key] ([double]$s.Mem) }
                        $state.Prev[$p.Key] = @{ Cpu = $s.Cpu; At = $now }
                    } else { $state.Prev.Remove($p.Key); $state.Hist[$p.Key].Clear(); $state.MemHist[$p.Key].Clear() }
                    & $render $p.Key
                }
                $state.DockerOn = [bool]$res.__docker
                $dockerLbl.Text = if ($state.DockerOn) { [string][char]0x25CF + ' Docker actief' } else { [string][char]0x25CB + ' Docker uit' }
                $dockerLbl.ForeColor = $script:Pal[$(if ($state.DockerOn) { 'success-ink' } else { 'text-muted' })]
                $script:Tips.SetToolTip($dockerLbl, "$($res.__dockerTip)`nKlik voor het overzicht")
                & $renderGroups
                Update-DevTrayText (@($projects | Where-Object { $state.Status[$_.Key].Running }).Count)
                $vmLbl.Text = if ($res.__vm) { 'WSL-VM ' + (& $fmtGB $res.__vm) } else { '' }
            } catch { }
            $state.Job.Dispose(); $state.Job = $null; $state.Handle = $null
            $statusTimer.Interval = 3000
        } elseif (-not $state.Handle) {
            $ps = [PowerShell]::Create()
            [void]$ps.AddScript({
                param($lib)
                . $lib
                $d = Get-DevDockerSnapshot
                $ds = Start-DevDockerStats (Get-DevProjects) $d
                $r = @{}; $all = $null; $wsl = @()
                foreach ($p in Get-DevProjects) {
                    $s = Get-DevStatus $p $d
                    if ($p.Host -eq 'win' -and $s.Procs.Count) {
                        # Sum CPU time and memory over the whole process tree.
                        if (-not $all) {
                            $all = Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, KernelModeTime, UserModeTime, WorkingSetSize
                            $kids = $all | Group-Object ParentProcessId -AsHashTable -AsString
                            $byId = $all | Group-Object ProcessId -AsHashTable -AsString
                        }
                        $queue = [Collections.Generic.Queue[string]]::new(); $seen = @{}
                        foreach ($e in $s.Procs) { $queue.Enqueue([string]$e.Pid) }
                        $cpu = 0.0; $mem = 0L
                        while ($queue.Count) {
                            $id = $queue.Dequeue(); if ($seen[$id]) { continue }; $seen[$id] = $true
                            $pr = $byId[$id]; if ($pr) { $pr = $pr[0]; $cpu += ($pr.KernelModeTime + $pr.UserModeTime) / 1e7; $mem += $pr.WorkingSetSize }
                            foreach ($k in @($kids[$id])) { if ($k) { $queue.Enqueue([string]$k.ProcessId) } }
                        }
                        $s.Cpu = $cpu; $s.Mem = $mem
                    } elseif ($p.Host -eq 'wsl' -and $s.Running) { $wsl += $p }
                    $s.Remove('Procs'); $r[$p.Key] = $s
                }
                # WSL: own process groups plus DDEV containers.
                $ws = Get-DevWslStats $wsl $ds
                foreach ($k in $ws.Keys) { $r[$k].Cpu = $ws[$k].Cpu; $r[$k].CpuPct = $ws[$k].CpuPct; $r[$k].Mem = $ws[$k].Mem }
                Add-DevHealth (Get-DevProjects) $r
                $r.__docker = $d.WinDocker -or $d.WslNames.Count -gt 0
                $r.__dockerTip = "Docker Desktop: $(if ($d.WinDocker) { 'aan' } else { 'uit' })`nWSL: $($d.WslNames.Count) container(s)"
                $r.__vm = (Get-Process -Name vmmemWSL, vmmem -ErrorAction SilentlyContinue | Measure-Object WorkingSet64 -Sum).Sum
                $r
            }).AddArgument($libPath)
            $state.Job = $ps; $state.Handle = $ps.BeginInvoke()
        }
    })

    # ---------------- updates ----------------
    # Kept in script scope, so a rebuild (text size, editor, other monitor) does not check again or lose the button.
    if (-not $script:Upd) { $script:Upd = @{ Info = $null; At = [datetime]::MinValue; Job = $null; Handle = $null; Mode = $null; Manual = $false } }
    $showUpdate = {
        $i = $script:Upd.Info; if (-not $i) { return }
        $updateBtn.Enabled = $true; Set-KmButtonText $updateBtn "Bijwerken naar $($i.Version)"
        $updateBtn.Left = $stopAll.Left - $updateBtn.Width - (& $sz 10); $updateBtn.Visible = $true
    }
    $startUpdateJob = {
        param([string]$Mode, [scriptblock]$Script, $Arg)
        $ps = [PowerShell]::Create(); [void]$ps.AddScript($Script).AddArgument($libPath).AddArgument($Arg)
        $script:Upd.Mode = $Mode; $script:Upd.Job = $ps; $script:Upd.Handle = $ps.BeginInvoke()
    }
    $installUpdate = {
        if (-not $script:Upd.Info -or $script:Upd.Handle) { return }
        Set-KmButtonText $updateBtn 'Bijwerken...'; $updateBtn.Enabled = $false
        & $startUpdateJob 'install' { param($lib, $u) $ProgressPreference = 'SilentlyContinue'; . $lib; Install-DevUpdate $u } $script:Upd.Info
    }
    $runCheck = { $script:Upd.At = Get-Date; & $startUpdateJob 'check' { param($lib) . $lib; Get-DevUpdate } $null }
    $verText = $verLbl.Text
    $checkUpdate = {
        if (-not $env:DEVMENU_EXE) { $verLbl.Text = "$verText $([char]0xB7) updates alleen vanuit devmenu.exe"; return }
        if ($script:Upd.Handle) { return }
        $verLbl.Text = "$verText $([char]0xB7) controleren..."; $script:Upd.Manual = $true; & $runCheck
    }
    & $showUpdate

    # ---------------- website poller ----------------
    # Due sites are checked in a background runspace; a notice goes out when a site goes offline or comes back.
    $sitesLib = Join-Path $PSScriptRoot 'devsites.ps1'
    $pollSites = {
        $m = $script:SiteMon
        if ($m.Handle -and $m.Handle.IsCompleted) {
            $res = $null; try { $res = $m.Job.EndInvoke($m.Handle) | Select-Object -First 1 } catch { }
            $m.Job.Dispose(); $m.Job = $null; $m.Handle = $null
            if ($res) {
                foreach ($s in $m.Sites) {
                    $r = $res[$s.Name]; $e = $m.Entries[$s.Name]; if (-not $r -or -not $e) { continue }
                    switch (Update-DevSiteEntry $e $r) {
                        'down' { Show-DevNotice $null "$($s.Name) is offline" (Format-DevSiteDetail $e) }
                        'up'   { Show-DevNotice $null "$($s.Name) is weer online" (Format-DevSiteDetail $e) 'Info' }
                    }
                }
            }
            $sitesPanel.Invalidate()
        } elseif (-not $m.Handle) {
            $due = @($m.Sites | Where-Object { Test-DevSiteDue $m.Entries[$_.Name] $_ })
            if (-not $due.Count) { return }
            $ps = [PowerShell]::Create(); [void]$ps.AddScript({ param($lib, $sites) . $lib; Invoke-DevSiteChecks $sites }).AddArgument($sitesLib).AddArgument($due)
            $m.Job = $ps; $m.Handle = $ps.BeginInvoke()
        }
    }

    # ---------------- live log tail + sync status ----------------
    $logTimer = [Windows.Forms.Timer]@{ Interval = 1000 }
    $logTimer.Add_Tick({
        & $pollSites
        # Updates: check at start and every 6 hours (exe only); installing runs in the same background slot.
        $up = $script:Upd
        if ($up.Handle -and $up.Handle.IsCompleted) {
            $res = $null; $err = $null
            try { $res = $up.Job.EndInvoke($up.Handle) | Select-Object -First 1 } catch { $err = if ($_.Exception.InnerException) { $_.Exception.InnerException } else { $_.Exception } }
            $up.Job.Dispose(); $up.Job = $null; $up.Handle = $null
            if ($up.Mode -eq 'install') {
                if ($err) { & $showUpdate; [void][Windows.Forms.MessageBox]::Show($form, $err.Message, 'Devmenu bijwerken', 'OK', 'Warning') }
                else { Start-DevExeDelayed; $state.Quit = $true; $form.Close(); Stop-DevSelf }   # never linger: the new exe takes over
            } else {
                if ($res -and $res.Version -ne "$($up.Info.Version)") {
                    $up.Info = $res; & $showUpdate
                    if (-not $up.Manual) { Show-DevNotice $null "Devmenu $($res.Version) is beschikbaar" 'Klik op Bijwerken onderin het devmenu.' }
                }
                if ($up.Manual) {
                    $verLbl.Text = "$verText $([char]0xB7) " + $(if ($err) { 'controle mislukt' } elseif ($up.Info) { "$($up.Info.Version) staat klaar" } else { 'nieuwste versie' })
                    if ($err) { $script:Tips.SetToolTip($verLbl, $err.Message) }
                }
            }
            $up.Manual = $false
        } elseif ($env:DEVMENU_EXE -and -not $up.Handle -and ((Get-Date) - $up.At).TotalHours -ge 6) {
            & $runCheck
        }
        # Git (every 30 s), tickets (every 60 s) and .NET detection (once) in a background runspace.
        if ($state.WorkHandle -and $state.WorkHandle.IsCompleted) {
            try {
                $res = $state.WorkJob.EndInvoke($state.WorkHandle)[0]
                foreach ($k in $res.Keys) {
                    $old = $state.Work[$k]; $new = $res[$k]
                    if ($null -eq $new.Tickets -and $old) { $new.Tickets = $old.Tickets }
                    if (-not $new.ContainsKey('Dotnet') -and $old -and $old.ContainsKey('Dotnet')) { $new.Dotnet = $old.Dotnet }
                    $state.Work[$k] = $new; & $renderWork $k
                }
            } catch { }
            $state.WorkJob.Dispose(); $state.WorkJob = $null; $state.WorkHandle = $null
        } elseif (-not $state.WorkHandle -and ((Get-Date) - $state.WorkAt).TotalSeconds -ge 30) {
            $withTickets = ((Get-Date) - $state.TicketsAt).TotalSeconds -ge 60
            $state.WorkAt = Get-Date; if ($withTickets) { $state.TicketsAt = Get-Date }
            $ps = [PowerShell]::Create()
            [void]$ps.AddScript({
                param($lib, $withTickets, $detect)
                . $lib
                $r = @{}
                foreach ($p in Get-DevProjects) {
                    $w = @{ Git = (Get-DevGitStatus $p); Tickets = $(if ($withTickets) { Get-DevTicketCount $p }) }
                    # .NET detection (bin/obj list, $null = no .NET) only until it succeeded once per project.
                    if ($p.Key -in $detect) { try { $w.Dotnet = Get-DevCleanTargets $p } catch { } }
                    $r[$p.Key] = $w
                }
                $r
            }).AddArgument($libPath).AddArgument($withTickets).AddArgument(@($projects.Key | Where-Object { -not ($state.Work[$_] -and $state.Work[$_].ContainsKey('Dotnet')) }))
            $state.WorkJob = $ps; $state.WorkHandle = $ps.BeginInvoke()
        }
        foreach ($key in @($state.Expanded.Keys | Where-Object { $state.Expanded[$_] })) {
            $f = Get-DevLogPath $key; $box = $state.Cards[$key].LogBox
            if (-not (Test-Path $f)) { continue }
            try {
                $fs = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite, Delete')
                try {
                    if ($fs.Length -lt $state.Offsets[$key]) { $state.Offsets[$key] = 0L; $box.Clear() }
                    if ($fs.Length -gt $state.Offsets[$key]) {
                        if ($state.Offsets[$key] -eq 0) { $box.Clear() }   # drop the "no log yet" placeholder
                        $fs.Seek($state.Offsets[$key], 'Begin') | Out-Null
                        $buf = [byte[]]::new($fs.Length - $state.Offsets[$key])
                        $read = $fs.Read($buf, 0, $buf.Length)
                        $state.Offsets[$key] += $read
                        $box.AppendText(((Remove-DevAnsi ([Text.Encoding]::UTF8.GetString($buf, 0, $read))) -replace "(?<!\r)\n", "`r`n"))
                    }
                } finally { $fs.Dispose() }
            } catch { }
        }
    })

    # ---------------- keys, persistence ----------------
    $form.Add_KeyDown({
        $e = $_
        if ($search.Focused) {
            # Esc clears the search, a second Esc closes it; Enter starts/stops the first match.
            if ($e.KeyCode -eq 'Escape') { if ($search.Text) { $search.Text = '' } else { & $closeSearch }; $e.SuppressKeyPress = $true }
            elseif ($e.KeyCode -eq 'Enter') {
                $first = $projects | Where-Object { $state.Cards[$_.Key].Panel.Tag.Match } | Select-Object -First 1
                if ($first) { & $toggleAction $first.Key }
                $e.SuppressKeyPress = $true
            }
            return
        }
        if ($e.KeyCode -eq 'Escape') { if ($search.Parent.Visible) { & $closeSearch } else { & $hideWindow }; return }
        if (($e.KeyCode -eq 'K' -and $e.Control) -or $e.KeyCode -in 'OemQuestion', 'Divide') { & $openSearch; $e.SuppressKeyPress = $true; return }
        if ($e.KeyCode -eq 'S' -and $e.Control -and $e.Shift) { & $openSsh; $e.SuppressKeyPress = $true; return }
        $n = [int]$_.KeyCode - [int][Windows.Forms.Keys]::D1
        if ($n -lt 0 -or $n -gt 8) { $n = [int]$_.KeyCode - [int][Windows.Forms.Keys]::NumPad1 }
        if ($n -ge 0 -and $n -le 8 -and $n -lt $projects.Count) { & $toggleAction $projects[$n].Key }
    })
    if ($null -ne $script:Cfg.X) {
        $form.StartPosition = 'Manual'
        $form.Location = [Drawing.Point]::new($script:Cfg.X, $script:Cfg.Y)
        if (-not ([Windows.Forms.Screen]::AllScreens | Where-Object { $_.WorkingArea.Contains([Drawing.Point]::new($script:Cfg.X + 40, $script:Cfg.Y + 20)) })) { $form.StartPosition = 'CenterScreen' }
    }
    foreach ($k in $script:Cfg.Expanded) { if ($state.Cards[$k]) { & $toggleLog $k } }
    $script:NoteCounts = Get-DevNoteCounts
    foreach ($p in $projects) { & $renderNotes $p.Key }
    Update-DevNotesTheme   # a rebuild (text size, DPI) also reaches an open notes window
    if ($state.Tab) { & $applyFilter } else { & $renderSites -NoLayout }
    & $renderGroups
    & $relayout

    $form.Add_Shown({
        foreach ($p in $projects) { & $render $p.Key }
        if ($script:ReopenPicker) { $script:ReopenPicker = $false; & $openPicker }
    })

    # ---------------- tray: hide, show, quit ----------------
    $saveSettings = {
        @{ X = $form.Left; Y = $form.Top; Expanded = @($state.Expanded.Keys | Where-Object { $state.Expanded[$_] })
           Theme = $script:Cfg.Theme; TextSize = $script:Cfg.TextSize; Autostart = $script:Cfg.Autostart; Tab = $state.Tab; SshHost = $script:Cfg.SshHost } | ConvertTo-Json | Set-Content $settingsFile -Encoding utf8
    }
    $hideWindow = { & $saveSettings; $form.Hide() }
    $showWindow = {
        param([string]$LogKey)
        if ($state.DpiMoved) { & $rebuildDpi; return }
        if (-not $form.Visible) { $form.Show() }
        if ($form.WindowState -eq 'Minimized') { $form.WindowState = 'Normal' }
        $form.Activate()
        if ($LogKey -and $state.Cards[$LogKey] -and -not $state.Expanded[$LogKey]) { & $toggleLog $LogKey }
    }
    # Used by the tray menu (devtray.ps1); the tray icon itself outlives this window.
    # Notes changed (new, moved, deleted): recount for the card buttons.
    $notesChanged = { $script:NoteCounts = Get-DevNoteCounts; foreach ($p in $projects) { & $renderNotes $p.Key } }
    $script:Gui = @{ Projects = $projects; State = $state; Show = $showWindow; Toggle = $toggleAction; Group = $groupAction; GroupUp = $groupUp; Ssh = $openSsh; NotesChanged = $notesChanged
                     Quit = { $state.Quit = $true; $form.Close() }
                     Autostart = { $on = -not (Test-Path (Get-DevStartupLink)); Set-DevAutostart $on; $script:Cfg.Autostart = $on; & $saveSettings } }
    $form.Add_FormClosing({
        # X, Alt+F4: hide to the tray. Quitting, a rebuild or Windows shutting down really closes.
        if (-not $state.Quit -and -not $state.Rebuild -and $_.CloseReason -eq 'UserClosing') { $_.Cancel = $true; & $hideWindow; return }
        & $saveSettings
        $statusTimer.Stop(); $logTimer.Stop()
        if ($state.Rebuild -eq 'picker') { $script:ReopenPicker = $true }
    })
    # Dragged onto a monitor with another scale: no WinForms scaling; rebuild at the new DPI once the drag ends.
    # Monitor settings changed while idle: rebuild right away (a hidden window rebuilds when it is shown).
    $rebuildDpi = { $state.Rebuild = 'dpi'; $form.Close() }
    $form.Add_DpiChanged({ $_.Cancel = $true; $state.DpiMoved = $true; if (-not $state.Moving -and $form.Visible) { [void]$form.BeginInvoke([Action]{ & $rebuildDpi }) } })
    $form.Add_ResizeBegin({ $state.Moving = $true })
    $form.Add_ResizeEnd({ $state.Moving = $false; if ($state.DpiMoved) { & $rebuildDpi } })
    $ctx = [Windows.Forms.ApplicationContext]::new()
    $form.Add_FormClosed({ $script:Gui = $null; $ctx.ExitThread() })   # no tray actions on a disposed window during a rebuild

    $statusTimer.Start(); $logTimer.Start()
    # Ctrl+Alt+N: registered once the popup is up, so compiling its helper does not slow the start.
    if ($null -eq $script:NotesHotkey) {
        $hkTimer = [Windows.Forms.Timer]@{ Interval = 1500 }
        $hkTimer.Add_Tick({ $this.Stop(); $this.Dispose(); Register-DevNotesHotkey })
        $hkTimer.Start()
    }
    # Create the window handle even when starting hidden: the launcher finds the window by its title to show it.
    $pref = 2  # DWMWCP_ROUND: rounded window corners on Windows 11
    [void][DevWin]::DwmSetWindowAttribute($form.Handle, 33, [ref]$pref, 4)
    if (-not $Hidden) { $form.Show() }
    [Windows.Forms.Application]::Run($ctx)
    $form.Dispose()
    return $state.Rebuild
}
