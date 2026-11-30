# Nicell Shield - the dashboard window (dark, Nicell violet, custom painted).

$script:Scale  = 1.0
$script:Status = @{ Title = 'STARTING'; Sub = ''; Color = $null; Score = 0 }
$script:Hit    = @{}
$script:Drag   = @{ On = $false; X = 0; Y = 0 }
$script:BrushCache = @{}
$script:FeedSink = $null
$script:PreviewMode = $false

function Sz {
    param([double]$N)
    return [int][Math]::Round($N * $script:Scale)
}

function Initialize-Dpi {
    $script:Scale = 1.0
    try {
        Add-Type -Namespace NicellNative -Name User32 -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();' -ErrorAction Stop
        [void][NicellNative.User32]::SetProcessDPIAware()
    } catch { Add-Err 'Initialize-Dpi' $_ }
    # Own taskbar identity, so the window is "Nicell Shield" and not grouped under Windows PowerShell.
    try {
        Add-Type -Namespace NicellNative -Name Shell32 -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);' -ErrorAction Stop
        [void][NicellNative.Shell32]::SetCurrentProcessExplicitAppUserModelID('Nicell.Shield')
    } catch { Add-Err 'Initialize-Dpi.appid' $_ }
    try {
        $g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
        $script:Scale = [double]$g.DpiX / 96.0
        $g.Dispose()
    } catch { Add-Err 'Initialize-Dpi.read' $_ }
    if ($script:Scale -lt 1.0) { $script:Scale = 1.0 }
    if ($script:Scale -gt 3.0) { $script:Scale = 3.0 }
}

function Initialize-Theme {
    $c = @{}
    $c.Ink     = [System.Drawing.Color]::FromArgb(5, 5, 6)
    $c.Panel   = [System.Drawing.Color]::FromArgb(11, 11, 17)
    $c.Panel2  = [System.Drawing.Color]::FromArgb(20, 18, 32)
    $c.Hover   = [System.Drawing.Color]::FromArgb(34, 30, 58)
    $c.Line    = [System.Drawing.Color]::FromArgb(46, 42, 74)
    $c.Violet  = [System.Drawing.Color]::FromArgb(155, 140, 255)
    $c.Lilac   = [System.Drawing.Color]::FromArgb(227, 214, 255)
    $c.White   = [System.Drawing.Color]::FromArgb(255, 255, 255)
    $c.Dim     = [System.Drawing.Color]::FromArgb(138, 132, 168)
    $c.Faint   = [System.Drawing.Color]::FromArgb(74, 70, 100)
    $c.Ok      = [System.Drawing.Color]::FromArgb(72, 240, 190)
    $c.Warn    = [System.Drawing.Color]::FromArgb(255, 190, 80)
    $c.Risk    = [System.Drawing.Color]::FromArgb(255, 78, 120)
    $c.Magenta = [System.Drawing.Color]::FromArgb(255, 78, 199)
    $script:C = $c

    $fz = 1.0
    if ($script:Fit -and ([double]$script:Fit -gt 0)) { $fz = [double]$script:Fit }
    $f = @{}
    $f.Brand = New-Object System.Drawing.Font('Segoe UI Semibold', [single](15 * $fz))
    $f.Sub   = New-Object System.Drawing.Font('Consolas', [single](8.5 * $fz))
    $f.Title = New-Object System.Drawing.Font('Consolas', [single](8.5 * $fz), [System.Drawing.FontStyle]::Bold)
    $f.Body  = New-Object System.Drawing.Font('Segoe UI', [single](9 * $fz))
    $f.Mono  = New-Object System.Drawing.Font('Consolas', [single](9 * $fz))
    $f.Small = New-Object System.Drawing.Font('Consolas', [single](8 * $fz))
    $f.Big   = New-Object System.Drawing.Font('Segoe UI Semibold', [single](14 * $fz))
    $f.Score = New-Object System.Drawing.Font('Consolas', [single](25 * $fz), [System.Drawing.FontStyle]::Bold)
    $f.Btn   = New-Object System.Drawing.Font('Segoe UI Semibold', [single](9 * $fz))
    $f.BtnBig = New-Object System.Drawing.Font('Segoe UI Semibold', [single](11 * $fz))
    $f.Feed  = New-Object System.Drawing.Font('Consolas', [single](8.5 * $fz))
    $script:F = $f

    $p = @{}
    $p.Line   = New-Object System.Drawing.Pen($c.Line, 1)
    $p.Violet = New-Object System.Drawing.Pen($c.Violet, 1)
    $p.Faint  = New-Object System.Drawing.Pen($c.Faint, 1)
    $script:P = $p

    $t = @{}
    $t.Left   = [System.Windows.Forms.TextFormatFlags]'NoPrefix, EndEllipsis, SingleLine, VerticalCenter, Left'
    $t.Right  = [System.Windows.Forms.TextFormatFlags]'NoPrefix, EndEllipsis, SingleLine, VerticalCenter, Right'
    $t.Center = [System.Windows.Forms.TextFormatFlags]'NoPrefix, EndEllipsis, SingleLine, VerticalCenter, HorizontalCenter'
    $t.Wrap   = [System.Windows.Forms.TextFormatFlags]'NoPrefix, WordBreak, HorizontalCenter, Top'
    $script:TF = $t
    $script:Status.Color = $c.Dim
}

function Get-Brush {
    param($Color)
    $k = [string]$Color.ToArgb()
    if (-not $script:BrushCache.ContainsKey($k)) { $script:BrushCache[$k] = New-Object System.Drawing.SolidBrush($Color) }
    return $script:BrushCache[$k]
}

function Draw-Txt {
    param($G, [string]$Text, $Font, $Color, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Align = 'Left')
    if (($W -le 0) -or ($H -le 0) -or (-not $Text)) { return }
    $r = New-Object System.Drawing.Rectangle($X, $Y, $W, $H)
    [System.Windows.Forms.TextRenderer]::DrawText($G, $Text, $Font, $r, $Color, $script:TF[$Align])
}

function Draw-Bars {
    param($G, [int]$X, [int]$Y, [int]$H, [int]$Level, $Color)
    $bw = Sz 3
    $gap = Sz 2
    for ($i = 0; $i -lt 4; $i++) {
        $bh = [int]($H * ($i + 1) / 4)
        $br = Get-Brush $script:C.Faint
        if ($i -lt $Level) { $br = Get-Brush $Color }
        $G.FillRectangle($br, ($X + $i * ($bw + $gap)), ($Y + $H - $bh), $bw, $bh)
    }
}

function Get-BadgeWidth {
    param([string]$Text)
    if (-not $Text) { return 0 }
    if (-not $script:BadgeW) { $script:BadgeW = @{} }
    if (-not $script:BadgeW.ContainsKey($Text)) {
        $m = (Sz 10) + [int]($Text.Length * (Sz 6))
        try { $m = [int][System.Windows.Forms.TextRenderer]::MeasureText($Text, $script:F.Small).Width + (Sz 4) } catch { }
        $script:BadgeW[$Text] = $m
    }
    return [int]$script:BadgeW[$Text]
}

function Draw-Badge {
    param($G, [string]$Text, $Color, [int]$Right, [int]$Y, [int]$H)
    if (-not $Text) { return }
    $w = Get-BadgeWidth $Text
    $x = $Right - $w
    $pen = New-Object System.Drawing.Pen($Color, 1)
    $G.DrawRectangle($pen, $x, ($Y + 1), $w, ($H - 3))
    $pen.Dispose()
    Draw-Txt $G $Text $script:F.Small $Color $x $Y $w $H 'Center'
}

function Draw-Frame {
    param($G, $Ctl, [string]$Title, [string]$RightText = '')
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    $G.Clear($script:C.Panel)
    $G.DrawRectangle($script:P.Line, 0, 0, ($w - 1), ($h - 1))
    $a = Sz 12
    $G.DrawLine($script:P.Violet, 0, 0, $a, 0)
    $G.DrawLine($script:P.Violet, 0, 0, 0, $a)
    $G.DrawLine($script:P.Violet, ($w - 1 - $a), ($h - 1), ($w - 1), ($h - 1))
    $G.DrawLine($script:P.Violet, ($w - 1), ($h - 1 - $a), ($w - 1), ($h - 1))
    Draw-Txt $G $Title $script:F.Title $script:C.Violet (Sz 12) (Sz 5) ([int]($w * 0.6)) (Sz 20) 'Left'
    if ($RightText) { Draw-Txt $G $RightText $script:F.Small $script:C.Dim ([int]($w * 0.4)) (Sz 5) ([int]($w * 0.6) - (Sz 12)) (Sz 20) 'Right' }
    $G.DrawLine($script:P.Line, (Sz 12), (Sz 27), ($w - (Sz 12)), (Sz 27))
}

function Add-Hit {
    param([string]$Kind, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Title, [string]$Text)
    [void]$script:Hit[$Kind].Add(@{ X = $X; Y = $Y; W = $W; H = $H; Title = $Title; Text = $Text })
}

function Get-StateColor {
    param([string]$State)
    if (($State -eq 'ON') -or ($State -eq 'CLEAR')) { return $script:C.Ok }
    if ($State -eq 'WATCH') { return $script:C.Warn }
    if (($State -eq 'ALERT') -or ($State -eq 'OFF')) { return $script:C.Risk }
    return $script:C.Faint
}

function Get-SecShort {
    param([string]$Auth)
    if (-not $Auth) { return '' }
    if ($Auth -match '^(?i)open') { return 'OPEN' }
    if ($Auth -match '(?i)wpa3') { return 'WPA3' }
    if ($Auth -match '(?i)wpa2.*enterprise') { return 'WPA2-ENT' }
    if ($Auth -match '(?i)wpa2') { return 'WPA2' }
    if ($Auth -match '(?i)wpa') { return 'WPA' }
    if ($Auth -match '(?i)wep') { return 'WEP' }
    $u = $Auth.ToUpper()
    if ($u.Length -gt 9) { $u = $u.Substring(0, 9) }
    return $u
}

# ----------------------------------------------------------------------------
# Painters
# ----------------------------------------------------------------------------
function Draw-Header {
    param($G, $Ctl)
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    $G.Clear($script:C.Ink)
    $G.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $G.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit

    $font = $script:F.Brand
    $ff = $font.FontFamily
    $emPx = [double]$font.SizeInPoints * [double]$G.DpiY / 72.0
    $ascPx = $emPx * [double]$ff.GetCellAscent($font.Style) / [double]$ff.GetEmHeight($font.Style)
    $cellH = [double]$font.GetHeight($G)
    $ty = ($h - $cellH) / 2.0
    $base = $ty + $ascPx
    $cap = $emPx * 0.70

    # the N: solid letter with construction lines, as in the Nicell mark
    $nx = [double](Sz 18)
    $nh = $cap
    $nw = $cap * 0.86
    $ny = $base - $nh
    $stem = $nw * 0.27
    $ext = [double](Sz 6)
    $guide = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(150, 155, 140, 255), 1)
    $G.DrawLine($guide, [single]($nx - $ext), [single]$ny, [single]($nx + $nw + $ext), [single]$ny)
    $G.DrawLine($guide, [single]($nx - $ext), [single]$base, [single]($nx + $nw + $ext), [single]$base)
    $G.DrawLine($guide, [single]$nx, [single]($ny - $ext), [single]$nx, [single]($base + $ext))
    $G.DrawLine($guide, [single]($nx + $nw), [single]($ny - $ext), [single]($nx + $nw), [single]($base + $ext))
    $guide.Dispose()
    $wb = Get-Brush $script:C.White
    $G.FillRectangle($wb, [single]$nx, [single]$ny, [single]$stem, [single]$nh)
    $G.FillRectangle($wb, [single]($nx + $nw - $stem), [single]$ny, [single]$stem, [single]$nh)
    $pts = New-Object 'System.Drawing.PointF[]' 4
    $pts[0] = New-Object System.Drawing.PointF([single]$nx, [single]$ny)
    $pts[1] = New-Object System.Drawing.PointF([single]($nx + $stem), [single]$ny)
    $pts[2] = New-Object System.Drawing.PointF([single]($nx + $nw), [single]$base)
    $pts[3] = New-Object System.Drawing.PointF([single]($nx + $nw - $stem), [single]$base)
    $G.FillPolygon($wb, $pts)
    $vb = Get-Brush $script:C.Violet
    $hs = [double](Sz 3)
    foreach ($pt in @(@($nx, $ny), @(($nx + $nw), $ny), @($nx, $base), @(($nx + $nw), $base))) {
        $G.FillRectangle($vb, [single]($pt[0] - $hs / 2.0), [single]($pt[1] - $hs / 2.0), [single]$hs, [single]$hs)
    }

    $sf = [System.Drawing.StringFormat]::GenericTypographic
    $tx = $nx + $nw + ($emPx * 0.07)
    $G.DrawString('icell', $font, $wb, [single]$tx, [single]$ty, $sf)
    $wIcell = [double]$G.MeasureString('icell', $font, 1000, $sf).Width
    $sx = $tx + $wIcell + ($emPx * 0.45)
    $G.DrawString('SHIELD', $font, $vb, [single]$sx, [single]$ty, $sf)
    $wShield = [double]$G.MeasureString('SHIELD', $font, 1000, $sf).Width
    $tagX = [int]($sx + $wShield + (Sz 18))
    Draw-Txt $G '// PUBLIC NETWORK DEFENCE' $script:F.Sub $script:C.Dim $tagX 0 (Sz 260) $h 'Left'

    # right side: live dot, state, clock (the window buttons sit at the far right)
    $rx = $w - (Sz 96)
    Draw-Txt $G (Get-Date -Format 'HH:mm:ss') $script:F.Mono $script:C.Lilac ($rx - (Sz 78)) 0 (Sz 70) $h 'Right'
    $st = $script:Status
    $col = $st.Color
    if (-not $col) { $col = $script:C.Dim }
    Draw-Txt $G ([string]$st.Title) $script:F.Title $col ($rx - (Sz 330)) 0 (Sz 230) $h 'Right'
    $dot = Sz 7
    $pulse = (([int](Get-Date).Second % 2) -eq 0)
    $db = Get-Brush $script:C.Faint
    if ($script:Ui.Timer -and $script:Ui.Timer.Enabled -and $pulse) { $db = Get-Brush $col }
    $G.FillEllipse($db, ($rx - (Sz 348)), [int](($h - $dot) / 2), $dot, $dot)
    $G.DrawLine($script:P.Line, 0, ($h - 1), $w, ($h - 1))
}

function Draw-Status {
    param($G, $Ctl)
    Draw-Frame $G $Ctl 'SHIELD STATUS' ''
    $st = $script:Status
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    $G.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $col = $st.Color
    if (-not $col) { $col = $script:C.Dim }
    $top = Sz 38
    $d = [Math]::Min(($w - (Sz 110)), ($h - $top - (Sz 80)))
    if ($d -lt (Sz 60)) { $d = Sz 60 }
    $x = [int](($w - $d) / 2)
    $y = $top
    $pw = [single](Sz 9)
    $bg = New-Object System.Drawing.Pen($script:C.Line, $pw)
    $bg.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $bg.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $G.DrawArc($bg, $x, $y, $d, $d, 135, 270)
    $bg.Dispose()
    $score = [int]$st.Score
    if ($score -gt 0) {
        $fg = New-Object System.Drawing.Pen($col, $pw)
        $fg.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
        $fg.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
        $G.DrawArc($fg, $x, $y, $d, $d, 135, [single](270.0 * $score / 100.0))
        $fg.Dispose()
    }
    Draw-Txt $G ([string]$score) $script:F.Score $script:C.White $x ($y + [int]($d * 0.24)) $d ([int]($d * 0.36)) 'Center'
    Draw-Txt $G '% PROTECTED' $script:F.Small $script:C.Dim $x ($y + [int]($d * 0.60)) $d (Sz 16) 'Center'
    $ty = $y + $d + (Sz 2)
    Draw-Txt $G ([string]$st.Title) $script:F.Big $col (Sz 6) $ty ($w - (Sz 12)) (Sz 28) 'Center'
    $sub = [string]$st.Sub
    if ($sub) {
        $r = New-Object System.Drawing.Rectangle((Sz 12), ($ty + (Sz 30)), ($w - (Sz 24)), ($h - $ty - (Sz 36)))
        if (($r.Width -gt 0) -and ($r.Height -gt 0)) {
            [System.Windows.Forms.TextRenderer]::DrawText($G, $sub, $script:F.Body, $r, $script:C.Lilac, $script:TF.Wrap)
        }
    }
}

function Draw-KeyVals {
    param($G, $Rows, [int]$X, [int]$Y, [int]$W, [int]$H, [int]$KeyW)
    $n = @($Rows).Count
    if ($n -le 0) { return }
    $rh = [int]($H / $n)
    $i = 0
    foreach ($r in @($Rows)) {
        $yy = $Y + ($i * $rh)
        Draw-Txt $G ([string]$r[0]) $script:F.Small $script:C.Dim $X $yy $KeyW $rh 'Left'
        $col = $script:C.White
        if ($r.Count -gt 2 -and $r[2]) { $col = $r[2] }
        Draw-Txt $G ([string]$r[1]) $script:F.Mono $col ($X + $KeyW) $yy ($W - $KeyW) $rh 'Left'
        $i++
    }
}

function Draw-Link {
    param($G, $Ctl)
    $last = $script:Last
    $right = ''
    if ($last) { $right = 'scanned ' + $last.At.ToString('HH:mm:ss') }
    Draw-Frame $G $Ctl 'CURRENT LINK' $right
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    if (-not $last) {
        Draw-Txt $G 'Scanning the network...' $script:F.Body $script:C.Dim (Sz 14) (Sz 34) ($w - (Sz 28)) (Sz 24) 'Left'
        return
    }
    $ctx = $last.Ctx
    $net = $last.Audit.Net
    $lk = $script:Feed.Link
    $dash = '-'
    $name = [string]$ctx.NetName
    $sec = $dash
    $secCol = $script:C.White
    $ap = $dash
    $sig = $dash
    $sigCol = $script:C.White
    if (-not $ctx.IfIndex) {
        $name = 'not connected'
    } elseif (-not $ctx.IsWifi) {
        $sec = 'wired / other adapter'
    } else {
        $row = Find-Row $last.Audit.Rows 'Wi-Fi network'
        if ($row) {
            $parts = @(([string]$row.Detail) -split ' - ')
            if ($parts.Count -ge 2) { $sec = [string]$parts[1] }
            # short form for the narrow column; the full wording is in the module detail
            $sec = ($sec -replace '\s*\(.*$', '')
            $sec = ($sec -replace ' with a shared password', ' shared password')
            if ($sec -match '^OPEN') { $sec = 'OPEN - no encryption' }
            if ($sec.Length -gt 23) { $sec = $sec.Substring(0, 23) }
            if ([string]$row.Status -eq 'WARNING') { $secCol = $script:C.Warn } elseif ([string]$row.Status -eq 'OK') { $secCol = $script:C.Ok }
        }
        if ($lk) {
            if ($lk.Bssid) { $ap = [string]$lk.Bssid }
            if ([int]$lk.Signal -ge 0) {
                $sig = ('{0}%' -f $lk.Signal)
                if ([int]$lk.Channel -gt 0) { $sig += ('  ch {0}' -f $lk.Channel) }
                if ($lk.Band) { $sig += '  ' + [string]$lk.Band }
                $rad = ([string]$lk.Radio) -replace '^802\.', ''
                if ($rad -and (($sig.Length + $rad.Length + 2) -le 22)) { $sig += '  ' + $rad }
                if ([int]$lk.Signal -lt 35) { $sigCol = $script:C.Warn }
            }
        }
    }
    $ip = [string]$script:Feed.Dhcp.Ip
    if (-not $ip) { $ip = $dash }
    $left = @(
        @('NETWORK', $name, $script:C.Violet),
        @('SECURITY', $sec, $secCol),
        @('ACCESS POINT', $ap, $null),
        @('SIGNAL', $sig, $sigCol),
        @('YOUR ADDRESS', $ip, $null)
    )
    $gw = [string]$net.Gateway
    if (-not $gw) { $gw = $dash }
    $gm = [string]$net.GatewayMac
    if (-not $gm) { $gm = $dash }
    $dns = [string]$net.Dns
    if (-not $dns) { $dns = $dash }
    $dnsCol = $null
    if ($last.Audit.DnsOn) { $dns = 'encrypted - Quad9'; $dnsCol = $script:C.Ok }
    $dh = [string]$script:Feed.Dhcp.Server
    if (-not $dh) { $dh = $dash }
    $path = $dash
    $pathCol = $null
    $pr = Find-Row $last.Audit.Rows 'Internet path check'
    if ($pr) {
        if ([string]$pr.Status -eq 'OK') { $path = 'clean, real certs'; $pathCol = $script:C.Ok }
        elseif ([string]$pr.Status -eq 'RISK') { $path = 'INTERCEPTED'; $pathCol = $script:C.Risk }
        elseif ([string]$pr.Detail -match 'login page') { $path = 'Wi-Fi login page'; $pathCol = $script:C.Warn }
        else { $path = 'no internet / partial'; $pathCol = $script:C.Warn }
    }
    $rightRows = @(
        @('ROUTER', $gw, $null),
        @('ROUTER MAC', $gm, $null),
        @('DNS', $dns, $dnsCol),
        @('DHCP SERVER', $dh, $null),
        @('INTERNET PATH', $path, $pathCol)
    )
    $top = Sz 32
    $bodyH = $h - $top - (Sz 8)
    $half = [int](($w - (Sz 28)) / 2)
    Draw-KeyVals $G $left (Sz 14) $top $half $bodyH (Sz 104)
    Draw-KeyVals $G $rightRows ((Sz 14) + $half) $top $half $bodyH (Sz 110)
}

function Draw-Modules {
    param($G, $Ctl)
    $mods = @($script:Modules)
    $on = @($mods | Where-Object { $_ -and ($_.State -eq 'ON') }).Count
    $right = ''
    if ($mods.Count -gt 0) { $right = ('{0} of {1} on' -f $on, $mods.Count) }
    Draw-Frame $G $Ctl 'PROTECTION MODULES' $right
    $script:Hit['modules'] = New-Object System.Collections.ArrayList
    if ($mods.Count -eq 0) { return }
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    $cols = 3
    $rowsN = [int][Math]::Ceiling($mods.Count / 3.0)
    if ($rowsN -lt 5) { $rowsN = 5 }
    $top = Sz 32
    $padX = Sz 12
    $cw = [int](($w - (2 * $padX)) / $cols)
    $ch = [int](($h - $top - (Sz 6)) / $rowsN)
    $led = Sz 8
    for ($i = 0; $i -lt $mods.Count; $i++) {
        $m = $mods[$i]
        if (-not $m) { continue }
        $cx = $padX + (($i % $cols) * $cw)
        $cy = $top + ([int][Math]::Floor($i / $cols) * $ch)
        $col = Get-StateColor ([string]$m.State)
        $G.FillRectangle((Get-Brush $col), $cx, ($cy + [int](($ch - $led) / 2)), $led, $led)
        $stW = Sz 34
        $nameCol = $script:C.White
        if ($m.State -eq 'N/A') { $nameCol = $script:C.Dim }
        Draw-Txt $G ([string]$m.Name) $script:F.Small $nameCol ($cx + $led + (Sz 7)) $cy ($cw - $led - $stW - (Sz 16)) $ch 'Left'
        $label = [string]$m.State
        if ($label -eq 'N/A') { $label = '--' }
        Draw-Txt $G $label $script:F.Small $col ($cx + $cw - $stW - (Sz 8)) $cy $stW $ch 'Right'
        Add-Hit 'modules' $cx $cy $cw $ch ([string]$m.Name + ' [' + [string]$m.State + ']') ([string]$m.Detail + ' WHY IT MATTERS: ' + [string]$m.Why)
    }
}

function Draw-Detectors {
    param($G, $Ctl)
    $dets = @(Get-DetView)
    $hot = @($dets | Where-Object { ($_.State -eq 'ALERT') -or ($_.State -eq 'WATCH') }).Count
    $right = 'all clear'
    if ($hot -gt 0) { $right = ('{0} need attention' -f $hot) }
    Draw-Frame $G $Ctl 'THREAT DETECTORS' $right
    $script:Hit['detectors'] = New-Object System.Collections.ArrayList
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    $cols = 2
    $rowsN = [int][Math]::Ceiling($dets.Count / 2.0)
    $top = Sz 32
    $padX = Sz 12
    $cw = [int](($w - (2 * $padX)) / $cols)
    $ch = [int](($h - $top - (Sz 6)) / $rowsN)
    $led = Sz 8
    for ($i = 0; $i -lt $dets.Count; $i++) {
        $d = $dets[$i]
        $cx = $padX + ([int][Math]::Floor($i / $rowsN) * $cw)
        $cy = $top + (($i % $rowsN) * $ch)
        $col = Get-StateColor ([string]$d.State)
        $ly = $cy + [int](($ch - $led) / 2)
        if (($d.State -eq 'ALERT') -or ($d.State -eq 'WATCH')) {
            $G.FillEllipse((Get-Brush $col), $cx, $ly, $led, $led)
        } else {
            $pen = New-Object System.Drawing.Pen($col, 1)
            $G.DrawEllipse($pen, $cx, $ly, ($led - 1), ($led - 1))
            $pen.Dispose()
        }
        $stW = Sz 44
        $nameCol = $script:C.White
        if ($d.State -eq 'OFF') { $nameCol = $script:C.Dim }
        Draw-Txt $G ([string]$d.Name) $script:F.Body $nameCol ($cx + $led + (Sz 8)) $cy ($cw - $led - $stW - (Sz 18)) $ch 'Left'
        Draw-Txt $G ([string]$d.State) $script:F.Small $col ($cx + $cw - $stW - (Sz 8)) $cy $stW $ch 'Right'
        Add-Hit 'detectors' $cx $cy $cw $ch ([string]$d.Name + ' [' + [string]$d.State + ']') ([string]$d.Detail + ' WHAT THIS IS: ' + [string]$d.Why)
    }
}

function Draw-WifiRadar {
    param($G, $Ctl)
    $rows = @($script:Feed.WifiRows)
    $f = $script:Feed.WifiFind
    $right = ''
    if ($f) { $right = ('{0} in range, {1} open' -f $f.Total, $f.Open) }
    Draw-Frame $G $Ctl 'WI-FI RADAR' $right
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    $top = Sz 32
    if ($rows.Count -eq 0) {
        $msg = 'No Wi-Fi scan data yet.'
        if ($script:Last -and $script:Last.Ctx.IfIndex -and (-not $script:Last.Ctx.IsWifi)) { $msg = 'Not on Wi-Fi.' }
        Draw-Txt $G $msg $script:F.Body $script:C.Dim (Sz 14) $top ($w - (Sz 28)) (Sz 24) 'Left'
        return
    }
    $rh = Sz 20
    $max = [int][Math]::Floor(($h - $top - (Sz 6)) / $rh)
    $x = Sz 12
    $secW = Sz 62
    $chW = Sz 40
    $badgeW = Sz 46
    $nameW = $w - (2 * $x) - (Sz 26) - $secW - $chW - $badgeW
    $n = [Math]::Min($rows.Count, $max)
    for ($i = 0; $i -lt $n; $i++) {
        $r = $rows[$i]
        $y = $top + ($i * $rh)
        if (($i -eq ($max - 1)) -and ($rows.Count -gt $max)) {
            Draw-Txt $G ('+ {0} more networks' -f ($rows.Count - $i)) $script:F.Small $script:C.Dim $x $y ($w - (2 * $x)) $rh 'Left'
            break
        }
        $sig = [int]$r.Signal
        $lvl = 1
        if ($sig -ge 75) { $lvl = 4 } elseif ($sig -ge 50) { $lvl = 3 } elseif ($sig -ge 25) { $lvl = 2 }
        $col = $script:C.Lilac
        $badgeCol = $script:C.Dim
        if ($r.Flag -eq 'YOU') { $col = $script:C.Violet; $badgeCol = $script:C.Violet }
        elseif ($r.Flag -eq 'TOOL') { $col = $script:C.Risk; $badgeCol = $script:C.Risk }
        elseif ($r.Flag -eq 'OPEN') { $badgeCol = $script:C.Warn }
        Draw-Bars $G $x ($y + (Sz 4)) ($rh - (Sz 8)) $lvl $col
        Draw-Txt $G ([string]$r.Name) $script:F.Body $col ($x + (Sz 26)) $y $nameW $rh 'Left'
        $cht = ''
        if ([int]$r.Channel -gt 0) { $cht = ('ch{0}' -f $r.Channel) }
        Draw-Txt $G $cht $script:F.Small $script:C.Dim ($x + (Sz 26) + $nameW) $y $chW $rh 'Left'
        Draw-Txt $G (Get-SecShort ([string]$r.Sec)) $script:F.Small $script:C.Dim ($x + (Sz 26) + $nameW + $chW) $y $secW $rh 'Left'
        Draw-Badge $G ([string]$r.Flag) $badgeCol ($w - $x) $y $rh
    }
}

function Draw-BtRadar {
    param($G, $Ctl)
    $rows = @($script:Feed.BtRows)
    $paired = @(@($script:Feed.BtPaired) | Where-Object { $_ })
    $radio = [string]$script:Feed.BtRadio
    $right = 'radio ' + $radio.ToLower()
    if ($script:Ble.Mode -eq 'events') { $right = ('{0} devices in range' -f $rows.Count) }
    Draw-Frame $G $Ctl 'BLUETOOTH RADAR' $right
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    $top = Sz 32
    $x = Sz 12
    $rh = Sz 20
    $max = [int][Math]::Floor(($h - $top - (Sz 6)) / $rh)
    $pairLine = ('paired with this device: {0}' -f $paired.Count)
    if ($paired.Count -gt 0) { $pairLine += '  (' + (@($paired | Select-Object -First 4 | ForEach-Object { [string]$_.Name }) -join ', ') + ')' }
    if ($script:Ble.Mode -ne 'events') {
        $msg = 'Bluetooth scanning is not running.'
        $col = $script:C.Dim
        if ($radio -eq 'Off') { $msg = 'Bluetooth is OFF: nothing can reach this device over Bluetooth.'; $col = $script:C.Ok }
        elseif ($radio -eq 'Absent') { $msg = 'This PC has no Bluetooth radio.' }
        elseif ($script:Ble.Note) { $msg = 'Scanner unavailable: ' + [string]$script:Ble.Note }
        Draw-Txt $G $msg $script:F.Body $col $x $top ($w - (2 * $x)) (Sz 24) 'Left'
        Draw-Txt $G $pairLine $script:F.Small $script:C.Dim $x ($top + (Sz 24)) ($w - (2 * $x)) $rh 'Left'
        return
    }
    $max = $max - 1
    if ($max -lt 1) { $max = 1 }
    $typeW = Sz 92
    $rsW = Sz 44
    $badgeW = (Get-BadgeWidth 'FLIPPER') + (Sz 8)
    $nameW = $w - (2 * $x) - (Sz 26) - $typeW - $rsW - $badgeW
    if ($rows.Count -eq 0) {
        Draw-Txt $G 'Listening... no Bluetooth devices heard yet.' $script:F.Body $script:C.Dim $x $top ($w - (2 * $x)) (Sz 24) 'Left'
    }
    $n = [Math]::Min($rows.Count, $max)
    for ($i = 0; $i -lt $n; $i++) {
        $r = $rows[$i]
        $y = $top + ($i * $rh)
        if (($i -eq ($max - 1)) -and ($rows.Count -gt $max)) {
            Draw-Txt $G ('+ {0} more devices' -f ($rows.Count - $i)) $script:F.Small $script:C.Dim $x $y ($w - (2 * $x)) $rh 'Left'
            break
        }
        $rs = [int]$r.Rssi
        $lvl = 1
        if ($rs -ge -55) { $lvl = 4 } elseif ($rs -ge -67) { $lvl = 3 } elseif ($rs -ge -80) { $lvl = 2 }
        $col = $script:C.Lilac
        $badgeCol = $script:C.Dim
        if (($r.Flag -eq 'FLIPPER') -or ($r.Flag -eq 'TOOL')) { $col = $script:C.Risk; $badgeCol = $script:C.Risk }
        elseif ($r.Flag -eq 'KEYBD') { $col = $script:C.Warn; $badgeCol = $script:C.Warn }
        elseif ($r.Flag) { $badgeCol = $script:C.Warn }
        Draw-Bars $G $x ($y + (Sz 4)) ($rh - (Sz 8)) $lvl $col
        Draw-Txt $G ([string]$r.Name) $script:F.Body $col ($x + (Sz 26)) $y $nameW $rh 'Left'
        Draw-Txt $G ([string]$r.Type) $script:F.Small $script:C.Dim ($x + (Sz 26) + $nameW) $y $typeW $rh 'Left'
        Draw-Txt $G ([string]$rs) $script:F.Small $script:C.Dim ($x + (Sz 26) + $nameW + $typeW) $y $rsW $rh 'Left'
        Draw-Badge $G ([string]$r.Flag) $badgeCol ($w - $x) $y $rh
    }
    Draw-Txt $G $pairLine $script:F.Small $script:C.Dim $x ($h - $rh - (Sz 4)) ($w - (2 * $x)) $rh 'Left'
}

function Draw-Traffic {
    param($G, $Ctl)
    Draw-Frame $G $Ctl 'LIVE TRAFFIC' ''
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    $x = Sz 12
    $t = $script:Traffic
    if (-not $t) { return }

    # this PC's own speed, top right
    $sw2 = Sz 96
    Draw-Txt $G ('UP ' + (Format-Rate ([double]$t.Up))) $script:F.Small $script:C.Magenta ($w - $x - $sw2) (Sz 5) $sw2 (Sz 20) 'Right'
    Draw-Txt $G ('DOWN ' + (Format-Rate ([double]$t.Down))) $script:F.Small $script:C.Violet ($w - $x - (2 * $sw2)) (Sz 5) $sw2 (Sz 20) 'Right'

    # the last minute, one point per second: download in violet, upload in magenta
    $top = Sz 32
    $sh = Sz 40
    $gw = $w - (2 * $x)
    $hist = @($t.Hist)
    $max = 100000.0
    foreach ($p in $hist) {
        if ($p -and ([double]$p[0] -gt $max)) { $max = [double]$p[0] }
        if ($p -and ([double]$p[1] -gt $max)) { $max = [double]$p[1] }
    }
    $G.DrawLine($script:P.Line, $x, ($top + $sh), ($x + $gw), ($top + $sh))
    if ($hist.Count -ge 2) {
        $n = $hist.Count
        $step = [double]$gw / 59.0
        $x0 = [double]($x + $gw) - (($n - 1) * $step)
        $old = $G.SmoothingMode
        $G.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        foreach ($series in @(1, 0)) {
            $pts = New-Object 'System.Drawing.PointF[]' $n
            for ($i = 0; $i -lt $n; $i++) {
                $v = [double]$hist[$i][$series]
                $py = [double]($top + $sh) - (($v / $max) * [double]($sh - (Sz 16)))
                $pts[$i] = New-Object System.Drawing.PointF([single]($x0 + ($i * $step)), [single]$py)
            }
            $col = $script:C.Violet
            if ($series -eq 1) { $col = $script:C.Magenta }
            $pen = New-Object System.Drawing.Pen($col, [single]1.4)
            $G.DrawLines($pen, $pts)
            $pen.Dispose()
        }
        $G.SmoothingMode = $old
    }
    Draw-Txt $G ('scale ' + (Format-Rate $max)) $script:F.Small $script:C.Faint $x $top (Sz 130) (Sz 14) 'Left'

    # one row per device: what it is doing, in plain words
    $ry = $top + $sh + (Sz 8)
    $rh = Sz 19
    if (($t.Mode -ne 'live') -and (-not $t.Demo)) {
        $note = [string]$t.Note
        if (-not $note) { $note = 'Per-device traffic is starting...' }
        Draw-Txt $G $note $script:F.Small $script:C.Dim $x $ry ($w - (2 * $x)) $rh 'Left'
        $ry += $rh
    }
    $rows = @(@($t.Rows) | Where-Object { $_ })
    $maxRows = [int][Math]::Floor(($h - $ry - (Sz 6)) / $rh)
    if ($maxRows -lt 1) { return }
    if ($rows.Count -eq 0) {
        Draw-Txt $G 'No other devices seen yet.' $script:F.Body $script:C.Dim $x $ry ($w - (2 * $x)) (Sz 22) 'Left'
        return
    }
    $ipW = Sz 110
    $rateW = Sz 76
    $rh2 = Sz 35
    $bottom = $h - (Sz 6)
    $y = $ry
    $shown = 0
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $r = $rows[$i]
        $tag = [string]$r.Tag
        $kind = [string]$r.Kind
        $two = ($tag -or ($kind -ne 'quiet'))
        $need = $rh
        if ($two) { $need = $rh2 }
        $left = $rows.Count - $i
        # keep one line free for "+ N more devices" unless this is the last device
        $reserve = 0
        if ($left -gt 1) { $reserve = $rh }
        if (($y + $need + $reserve) -gt $bottom) {
            if (($y + $rh) -le $bottom) { Draw-Txt $G ('+ {0} more devices' -f $left) $script:F.Small $script:C.Dim $x $y ($w - (2 * $x)) $rh 'Left' }
            break
        }
        $col = $script:C.Lilac
        $doCol = $script:C.Dim
        if ($kind -eq 'risk') { $col = $script:C.Risk; $doCol = $script:C.Risk }
        elseif ($kind -eq 'warn') { $col = $script:C.Warn; $doCol = $script:C.Warn }
        elseif ($kind -eq 'ok') { $doCol = $script:C.Ok }
        elseif ($kind -eq 'info') { $doCol = $script:C.Lilac }
        $ipCol = $col
        if ($tag -eq 'ROUTER') { $ipCol = $script:C.Violet }
        Draw-Bars $G $x ($y + (Sz 4)) ($rh - (Sz 8)) ([int]$r.Level) $col
        Draw-Txt $G ([string]$r.Ip) $script:F.Mono $ipCol ($x + (Sz 26)) $y $ipW $rh 'Left'
        $tx = $x + (Sz 26) + $ipW
        if ($tag) {
            $bw = Get-BadgeWidth $tag
            $tagCol = $col
            if ($tag -eq 'ROUTER') { $tagCol = $script:C.Violet }
            Draw-Badge $G $tag $tagCol ($tx + $bw) $y $rh
            $tx = $tx + $bw + (Sz 8)
        }
        $rt = ''
        if ([double]$r.Rate -gt 0) { $rt = Format-Rate ([double]$r.Rate) }
        Draw-Txt $G $rt $script:F.Small $script:C.Dim ($w - $x - $rateW) $y $rateW $rh 'Right'
        if ($two) {
            # second line: what the device is doing, in full
            Draw-Txt $G ([string]$r.Doing) $script:F.Small $doCol ($x + (Sz 26)) ($y + (Sz 16)) ($w - (2 * $x) - (Sz 26)) (Sz 17) 'Left'
        } else {
            $dw = $w - $x - $rateW - $tx
            if ($dw -gt (Sz 20)) { Draw-Txt $G ([string]$r.Doing) $script:F.Small $doCol $tx $y $dw $rh 'Left' }
        }
        $y += $need
        $shown++
    }
    if (($rows.Count -le 1) -and (($y + (2 * $rh) + (Sz 4)) -le $bottom)) {
        Draw-Txt $G 'Only the router is visible: this hotspot keeps' $script:F.Small $script:C.Dim $x ($y + (Sz 4)) ($w - (2 * $x)) $rh 'Left'
        Draw-Txt $G 'guests apart from each other (good).' $script:F.Small $script:C.Dim $x ($y + $rh + (Sz 4)) ($w - (2 * $x)) $rh 'Left'
    }
}

function Draw-Endpoint {
    param($G, $Ctl)
    Draw-Frame $G $Ctl 'THIS DEVICE' ''
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    if (-not $script:Last) { return }
    $kb = @(@($script:Feed.Keyboards) | Where-Object { $_ })
    # one physical keyboard often shows up as several entries: count each device once
    $seenKb = @{}
    $bt = 0
    $usb = 0
    foreach ($k in $kb) {
        $key = [string]$k.Id
        if ($k.VidPid) { $key = ([string]$k.Bus + '|' + [string]$k.VidPid) }
        if ($seenKb.ContainsKey($key)) { continue }
        $seenKb[$key] = $true
        if ([string]$k.Bus -match 'Bluetooth') { $bt++ } elseif ([string]$k.Bus -eq 'USB') { $usb++ }
    }
    $kbText = ('{0} known' -f $seenKb.Count)
    if (($bt + $usb) -gt 0) { $kbText += (' ({0} USB, {1} BT)' -f $usb, $bt) }
    $kbCol = $null
    if (@($kb | Where-Object { $_.Suspicious }).Count -gt 0) { $kbText = ('SUSPECT - {0} known' -f $seenKb.Count); $kbCol = $script:C.Risk }

    $radio = [string]$script:Feed.BtRadio
    $btText = ('radio {0}, {1} paired' -f $radio.ToLower(), @($script:Feed.BtPaired).Count)
    if ($radio -eq 'Absent') { $btText = 'no Bluetooth radio' }
    $btCol = $null
    if ($radio -eq 'Off') { $btCol = $script:C.Ok }

    $ports = @(@($script:Feed.Ports) | Where-Object { $_ })
    $risky = @($ports | Where-Object { $_.Risky } | ForEach-Object { [string]$_.Port })
    $inbound = [bool]$script:Last.Audit.Info.Inbound
    $portText = ('{0} open' -f $ports.Count)
    $portCol = $null
    if ($inbound) { $portText += ', all shielded'; $portCol = $script:C.Ok }
    elseif ($risky.Count -gt 0) { $portText += (', {0} exposed' -f $risky.Count); $portCol = $script:C.Warn }

    $share = '-'
    $shareCol = $null
    $r = Find-Row $script:Last.Audit.Rows 'Remote access and sharing'
    if ($r) {
        if ([string]$r.Status -eq 'OK') { $share = 'nothing shared, RDP off'; $shareCol = $script:C.Ok }
        elseif ([string]$r.Status -eq 'INFO') { $share = 'present but shielded' }
        else { $share = 'sharing / RDP exposed'; $shareCol = $script:C.Warn }
    }
    $av = '-'
    $avCol = $null
    $r = Find-Row $script:Last.Audit.Rows 'Antivirus'
    if ($r) {
        if ([string]$r.Status -eq 'OK') { $av = 'real-time protection on'; $avCol = $script:C.Ok }
        elseif ([string]$r.Status -eq 'RISK') { $av = 'OFF'; $avCol = $script:C.Risk }
        else { $av = 'unknown' }
    }
    $vpn = 'not connected'
    $vpnCol = $script:C.Warn
    if ($script:Last.Audit.Vpn.FullTunnel) { $vpn = 'carrying your traffic'; $vpnCol = $script:C.Ok }
    $rows = @(
        @('KEYBOARDS', $kbText, $kbCol),
        @('BLUETOOTH', $btText, $btCol),
        @('OPEN PORTS', $portText, $portCol),
        @('SHARING', $share, $shareCol),
        @('ANTIVIRUS', $av, $avCol),
        @('VPN', $vpn, $vpnCol)
    )
    $top = Sz 32
    Draw-KeyVals $G $rows (Sz 12) $top ($w - (Sz 24)) ($h - $top - (Sz 8)) (Sz 86)
}

function Draw-Footer {
    param($G, $Ctl)
    $w = $Ctl.ClientSize.Width
    $h = $Ctl.ClientSize.Height
    $G.Clear($script:C.Ink)
    $G.DrawLine($script:P.Line, 0, 0, $w, 0)
    Draw-Txt $G 'Click any module or detector to read what it does and why it matters.' $script:F.Small $script:C.Dim (Sz 14) 0 ([int]($w * 0.55)) $h 'Left'
    $ble = ''
    if ($script:Ble.Mode -eq 'events') { $ble = ('  |  {0} Bluetooth adverts heard' -f $script:Ble.Total) }
    $meta = ('monitor check #{0}{1}  |  Nicell Shield {2}  |  nicell.ie' -f $script:Mon.Tick, $ble, $script:AppVersion)
    Draw-Txt $G $meta $script:F.Small $script:C.Dim ([int]($w * 0.45)) 0 ([int]($w * 0.55) - (Sz 14)) $h 'Right'
}

function Invoke-PanelPaint {
    param($Ctl, $E)
    try {
        $g = $E.Graphics
        $kind = [string]$Ctl.Tag
        if ($kind -eq 'header') { Draw-Header $g $Ctl }
        elseif ($kind -eq 'status') { Draw-Status $g $Ctl }
        elseif ($kind -eq 'control') { Draw-Frame $g $Ctl 'CONTROL' '' }
        elseif ($kind -eq 'endpoint') { Draw-Endpoint $g $Ctl }
        elseif ($kind -eq 'link') { Draw-Link $g $Ctl }
        elseif ($kind -eq 'modules') { Draw-Modules $g $Ctl }
        elseif ($kind -eq 'detectors') { Draw-Detectors $g $Ctl }
        elseif ($kind -eq 'feed') { Draw-Frame $g $Ctl 'LIVE FEED' 'newest at the bottom' }
        elseif ($kind -eq 'wifi') { Draw-WifiRadar $g $Ctl }
        elseif ($kind -eq 'bt') { Draw-BtRadar $g $Ctl }
        elseif ($kind -eq 'lan') { Draw-Traffic $g $Ctl }
        elseif ($kind -eq 'footer') { Draw-Footer $g $Ctl }
    } catch { Add-Err ('Paint ' + [string]$Ctl.Tag) $_ }
}

function Invoke-PanelClick {
    param($Ctl, $E)
    try {
        $kind = [string]$Ctl.Tag
        if (-not $script:Hit.ContainsKey($kind)) { return }
        foreach ($r in @($script:Hit[$kind])) {
            if (($E.X -ge $r.X) -and ($E.X -lt ($r.X + $r.W)) -and ($E.Y -ge $r.Y) -and ($E.Y -lt ($r.Y + $r.H))) {
                Add-FeedLine 'DETAIL' ([string]$r.Title + ' - ' + [string]$r.Text)
                return
            }
        }
    } catch { Add-Err 'Invoke-PanelClick' $_ }
}

# ----------------------------------------------------------------------------
# Live feed
# ----------------------------------------------------------------------------
function Add-FeedLine {
    param([string]$Level, [string]$Text)
    $rt = $script:Ui.FeedBox
    if (-not $rt) { return }
    try {
        $col = $script:C.Lilac
        if (($Level -eq 'ALERT') -or ($Level -eq 'ERROR')) { $col = $script:C.Risk }
        elseif (($Level -eq 'WARN') -or ($Level -eq 'WATCH')) { $col = $script:C.Warn }
        elseif ($Level -eq 'DETAIL') { $col = $script:C.White }
        elseif ($Level -eq 'OK') { $col = $script:C.Ok }
        if ($rt.TextLength -gt 30000) { $rt.Clear() }
        $rt.SelectionStart = $rt.TextLength
        $rt.SelectionLength = 0
        $rt.SelectionColor = $script:C.Faint
        $rt.AppendText((Get-Date -Format 'HH:mm:ss') + '  ')
        $rt.SelectionColor = $col
        $rt.AppendText($Text + "`r`n")
        $rt.SelectionStart = $rt.TextLength
        $rt.ScrollToCaret()
    } catch { }
}

# ----------------------------------------------------------------------------
# Window construction and layout
# ----------------------------------------------------------------------------
function New-DashPanel {
    param([string]$Kind)
    $p = New-Object System.Windows.Forms.Panel
    $p.Tag = $Kind
    $p.BackColor = $script:C.Panel
    try {
        $prop = [System.Windows.Forms.Control].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance, NonPublic')
        $prop.SetValue($p, $true, $null)
    } catch { Add-Err 'New-DashPanel.buffer' $_ }
    $p.Add_Paint({
        param($s, $e)
        Invoke-PanelPaint $s $e
    })
    $p.Add_MouseClick({
        param($s, $e)
        Invoke-PanelClick $s $e
    })
    $script:Ui.Form.Controls.Add($p)
    $script:Ui.Panels[$Kind] = $p
    return $p
}

function New-NeonButton {
    param([string]$Caption, $Accent, $Parent, $Font)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Caption
    $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $b.FlatAppearance.BorderColor = $Accent
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.MouseOverBackColor = $script:C.Hover
    $b.FlatAppearance.MouseDownBackColor = $script:C.Line
    $b.BackColor = $script:C.Panel2
    $b.ForeColor = $script:C.White
    $b.Font = $Font
    $b.UseVisualStyleBackColor = $false
    $b.TabStop = $false
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $Parent.Controls.Add($b)
    return $b
}

function Invoke-Layout {
    $ui = $script:Ui
    $f = $ui.Form
    if (-not $f) { return }
    $W = $f.ClientSize.Width
    $H = $f.ClientSize.Height
    $m = Sz 8
    $hdr = Sz 50
    $ftr = Sz 26
    $p = $ui.Panels
    $p['header'].SetBounds(1, 1, ($W - 2), $hdr)
    $p['footer'].SetBounds(1, ($H - $ftr - 1), ($W - 2), $ftr)
    $bw = Sz 40
    $ui.BtnClose.SetBounds(($W - 2 - $bw - (Sz 6)), (Sz 10), $bw, ($hdr - (Sz 20)))
    $ui.BtnMin.SetBounds(($W - 2 - (2 * $bw) - (Sz 12)), (Sz 10), $bw, ($hdr - (Sz 20)))

    $bodyY = $hdr + 1 + $m
    $bodyH = $H - $bodyY - $ftr - 1 - $m
    $lw = Sz 290
    $rw = Sz 430
    if ($W -lt (Sz 1300)) { $rw = Sz 380; $lw = Sz 270 }
    $cw = $W - $lw - $rw - (4 * $m)
    $x1 = $m
    $x2 = $x1 + $lw + $m
    $x3 = $x2 + $cw + $m

    # left column
    $ctlH = Sz 198
    $stH = [int]($bodyH * 0.37)
    if ($stH -lt (Sz 210)) { $stH = Sz 210 }
    $epH = $bodyH - $stH - $ctlH - (2 * $m)
    if ($epH -lt (Sz 120)) { $epH = Sz 120; $stH = $bodyH - $ctlH - $epH - (2 * $m) }
    $p['status'].SetBounds($x1, $bodyY, $lw, $stH)
    $p['control'].SetBounds($x1, ($bodyY + $stH + $m), $lw, $ctlH)
    $p['endpoint'].SetBounds($x1, ($bodyY + $stH + $ctlH + (2 * $m)), $lw, $epH)

    # buttons inside the control panel
    $bx = Sz 12
    $by = Sz 34
    $full = $lw - (2 * $bx)
    $gap = Sz 6
    $half = [int](($full - $gap) / 2)
    $bh = Sz 30
    $ui.BtnOn.SetBounds($bx, $by, $full, (Sz 40))
    $y2 = $by + (Sz 40) + $gap
    $ui.BtnDns.SetBounds($bx, $y2, $half, $bh)
    $ui.BtnScan.SetBounds(($bx + $half + $gap), $y2, $half, $bh)
    $y3 = $y2 + $bh + $gap
    $ui.BtnOff.SetBounds($bx, $y3, $half, $bh)
    $ui.BtnDisc.SetBounds(($bx + $half + $gap), $y3, $half, $bh)
    $y4 = $y3 + $bh + $gap
    $ui.BtnLog.SetBounds($bx, $y4, $half, $bh)
    $ui.BtnHelp.SetBounds(($bx + $half + $gap), $y4, $half, $bh)

    # centre column
    $linkH = Sz 150
    $modH = Sz 152
    $detH = Sz 208
    $feedH = $bodyH - $linkH - $modH - $detH - (3 * $m)
    if ($feedH -lt (Sz 96)) {
        $short = (Sz 96) - $feedH
        $detH = $detH - [int]($short / 2)
        $modH = $modH - [int]($short / 2)
        $feedH = Sz 96
    }
    $p['link'].SetBounds($x2, $bodyY, $cw, $linkH)
    $p['modules'].SetBounds($x2, ($bodyY + $linkH + $m), $cw, $modH)
    $p['detectors'].SetBounds($x2, ($bodyY + $linkH + $modH + (2 * $m)), $cw, $detH)
    $fy = $bodyY + $linkH + $modH + $detH + (3 * $m)
    $p['feed'].SetBounds($x2, $fy, $cw, $feedH)
    $ui.FeedBox.SetBounds((Sz 12), (Sz 32), ($cw - (Sz 24)), ($feedH - (Sz 40)))

    # right column
    $wifiH = [int](($bodyH - (2 * $m)) * 0.27)
    $btH = [int](($bodyH - (2 * $m)) * 0.31)
    $lanH = $bodyH - $wifiH - $btH - (2 * $m)
    $p['wifi'].SetBounds($x3, $bodyY, $rw, $wifiH)
    $p['bt'].SetBounds($x3, ($bodyY + $wifiH + $m), $rw, $btH)
    $p['lan'].SetBounds($x3, ($bodyY + $wifiH + $btH + (2 * $m)), $rw, $lanH)
}

function Initialize-Ui {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Initialize-Dpi
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $script:Fit = 1.0
    try {
        $wa0 = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $fitW = [double]$wa0.Width / (1412.0 * [double]$script:Scale)
        $fitH = [double]$wa0.Height / (824.0 * [double]$script:Scale)
        $fit = [Math]::Min(1.0, [Math]::Min($fitW, $fitH))
        if ($fit -lt 0.6) { $fit = 0.6 }
        if ($fit -lt 0.995) {
            $script:Fit = $fit
            $script:Scale = [double]$script:Scale * $fit
        }
    } catch { Add-Err 'Initialize-Ui.fit' $_ }
    Initialize-Theme

    $ui = $script:Ui
    $ui.Panels = @{}
    foreach ($k in @('modules', 'detectors')) { $script:Hit[$k] = New-Object System.Collections.ArrayList }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Nicell Shield'
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $form.BackColor = $script:C.Line
    $form.ForeColor = $script:C.White
    $form.Font = $script:F.Body
    $form.MaximizeBox = $false
    try { $form.Icon = [System.Drawing.SystemIcons]::Shield } catch { }
    try {
        if ($script:IconFile -and (Test-Path -LiteralPath $script:IconFile)) { $form.Icon = New-Object System.Drawing.Icon([string]$script:IconFile) }
    } catch { Add-Err 'Initialize-Ui.icon' $_ }
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $fw = [Math]::Min((Sz 1400), ($wa.Width - (Sz 12)))
    $fh = [Math]::Min((Sz 812), ($wa.Height - (Sz 12)))
    $form.Size = New-Object System.Drawing.Size($fw, $fh)
    $form.Location = New-Object System.Drawing.Point(($wa.X + [int](($wa.Width - $fw) / 2)), ($wa.Y + [int](($wa.Height - $fh) / 2)))
    $ui.Form = $form

    foreach ($k in @('header', 'footer', 'status', 'control', 'endpoint', 'link', 'modules', 'detectors', 'feed', 'wifi', 'bt', 'lan')) { [void](New-DashPanel $k) }
    $ui.Panels['header'].BackColor = $script:C.Ink
    $ui.Panels['footer'].BackColor = $script:C.Ink

    # window buttons
    $hdr = $ui.Panels['header']
    $ui.BtnMin = New-NeonButton '_' $script:C.Line $hdr $script:F.Btn
    $ui.BtnClose = New-NeonButton 'X' $script:C.Line $hdr $script:F.Btn
    $ui.BtnMin.BackColor = $script:C.Ink
    $ui.BtnClose.BackColor = $script:C.Ink
    $ui.BtnClose.FlatAppearance.MouseOverBackColor = $script:C.Risk

    # control buttons
    $ctl = $ui.Panels['control']
    $ui.BtnOn   = New-NeonButton 'ENGAGE SHIELD' $script:C.Ok $ctl $script:F.BtnBig
    $ui.BtnDns  = New-NeonButton 'SECURE DNS: OFF' $script:C.Violet $ctl $script:F.Btn
    $ui.BtnScan = New-NeonButton 'RESCAN / CLEAR' $script:C.Violet $ctl $script:F.Btn
    $ui.BtnOff  = New-NeonButton 'DISENGAGE' $script:C.Line $ctl $script:F.Btn
    $ui.BtnDisc = New-NeonButton 'KILL WI-FI' $script:C.Risk $ctl $script:F.Btn
    $ui.BtnLog  = New-NeonButton 'OPEN LOG' $script:C.Line $ctl $script:F.Btn
    $ui.BtnHelp = New-NeonButton 'README' $script:C.Line $ctl $script:F.Btn

    # live feed
    $rt = New-Object System.Windows.Forms.RichTextBox
    $rt.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $rt.BackColor = $script:C.Panel
    $rt.ForeColor = $script:C.Lilac
    $rt.Font = $script:F.Feed
    $rt.ReadOnly = $true
    $rt.HideSelection = $false
    $rt.DetectUrls = $false
    $rt.TabStop = $false
    $rt.ScrollBars = [System.Windows.Forms.RichTextBoxScrollBars]::None
    $rt.Cursor = [System.Windows.Forms.Cursors]::Default
    $ui.Panels['feed'].Controls.Add($rt)
    $ui.FeedBox = $rt
    $script:FeedSink = {
        param($Level, $Message)
        Add-FeedLine $Level $Message
    }

    $tray = New-Object System.Windows.Forms.NotifyIcon
    try { $tray.Icon = [System.Drawing.SystemIcons]::Shield } catch { }
    try {
        if ($script:IconFile -and (Test-Path -LiteralPath $script:IconFile)) { $tray.Icon = New-Object System.Drawing.Icon([string]$script:IconFile, 16, 16) }
    } catch { Add-Err 'Initialize-Ui.trayicon' $_ }
    $tray.Text = 'Nicell Shield'
    $tray.Visible = $true
    $ui.Tray = $tray

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 5000
    $ui.Timer = $timer
    $clock = New-Object System.Windows.Forms.Timer
    $clock.Interval = 1000
    $ui.Clock = $clock

    Invoke-Layout
}

function Update-Panels {
    $ui = $script:Ui
    if (-not $ui.Form) { return }
    foreach ($k in @($ui.Panels.Keys)) {
        try { $ui.Panels[$k].Invalidate($false) } catch { }
    }
}

function Update-Banner {
    $ui = $script:Ui
    $last = $script:Last
    if (-not $script:C) { return }
    try {
        $st = @{ Title = 'STARTING'; Sub = 'Scanning the network...'; Color = $script:C.Dim; Score = 0 }
        if ($last) {
            $st.Score = Get-Score
            $crit = @($script:Mon.Alerts.Values | Where-Object { $_.Severity -eq 'CRIT' } | Sort-Object { $_.At } -Descending)
            $warn = @($script:Mon.Alerts.Values | Where-Object { $_.Severity -eq 'WARN' } | Sort-Object { $_.At } -Descending)
            $missing = @($last.Audit.Info.Missing) + @($last.Guard.Missing)
            if ($crit.Count -gt 0) {
                $st.Title = 'THREAT DETECTED'
                $st.Color = $script:C.Risk
                $st.Sub = [string]$crit[0].Title + ' - see the live feed.'
            } elseif (-not $last.Ctx.IfIndex) {
                $st.Title = 'NO NETWORK'
                $st.Sub = 'Connect to Wi-Fi and it is scanned automatically.'
                if (Test-Armed) { $st.Sub = 'Shield is armed. ' + $st.Sub; $st.Color = $script:C.Ok }
            } elseif ($warn.Count -gt 0) {
                $st.Title = 'WARNING'
                $st.Color = $script:C.Warn
                $st.Sub = [string]$warn[0].Title + ' - see the live feed.'
            } elseif (Test-Armed) {
                $st.Title = 'SHIELD ARMED'
                $st.Color = $script:C.Ok
                $tips = @()
                if (-not $last.Audit.DnsOn) { $tips += 'encrypted DNS' }
                if (-not $last.Audit.Vpn.FullTunnel) { $tips += 'a VPN' }
                if ($tips.Count -gt 0) { $st.Sub = 'Still open: ' + ($tips -join ' and ') + '.' } else { $st.Sub = 'Everything is on.' }
            } elseif ($last.State.ShieldOn) {
                $st.Title = 'PARTLY ARMED'
                $st.Color = $script:C.Warn
                $st.Sub = ('{0} protection(s) not active. Press ENGAGE SHIELD.' -f $missing.Count)
            } else {
                $st.Title = 'SHIELD OFF'
                $st.Color = $script:C.Risk
                $st.Sub = ('{0} protection(s) not active. Press ENGAGE SHIELD.' -f $missing.Count)
            }
        }
        $script:Status = $st
        if ($ui.Form) {
            if ($null -eq $script:DohOk) { $script:DohOk = [bool](Test-DohSupported) }
            if ($last -and $last.Audit.DnsOn) { $ui.BtnDns.Text = 'SECURE DNS: ON'; $ui.BtnDns.FlatAppearance.BorderColor = $script:C.Ok }
            elseif (-not $script:DohOk) { $ui.BtnDns.Text = 'SECURE DNS: N/A'; $ui.BtnDns.FlatAppearance.BorderColor = $script:C.Line }
            else { $ui.BtnDns.Text = 'SECURE DNS: OFF'; $ui.BtnDns.FlatAppearance.BorderColor = $script:C.Violet }
            if ($last -and (Test-Armed)) { $ui.BtnOn.Text = 'SHIELD ENGAGED'; $ui.BtnOn.ForeColor = $script:C.Ok }
            else { $ui.BtnOn.Text = 'ENGAGE SHIELD'; $ui.BtnOn.ForeColor = $script:C.White }
            $tip = 'Nicell Shield - ' + [string]$st.Title
            if ($tip.Length -gt 60) { $tip = $tip.Substring(0, 60) }
            $ui.Tray.Text = $tip
            foreach ($k in @('header', 'status', 'detectors')) { $ui.Panels[$k].Invalidate($false) }
        }
    } catch { Add-Err 'Update-Banner' $_ }
}

function Set-Controls {
    param([bool]$Enabled, [string]$Text)
    $ui = $script:Ui
    if (-not $ui.Form) { return }
    try {
        foreach ($b in @($ui.BtnOn, $ui.BtnOff, $ui.BtnDns, $ui.BtnScan, $ui.BtnDisc, $ui.BtnLog, $ui.BtnHelp)) {
            if ($b) { $b.Enabled = $Enabled }
        }
        if ($Enabled) {
            $ui.Form.Cursor = [System.Windows.Forms.Cursors]::Default
            Update-Banner
        } else {
            $ui.Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
            if ($Text) {
                $script:Status = @{ Title = $Text; Sub = 'Working...'; Color = $script:C.Violet; Score = [int]$script:Status.Score }
                foreach ($k in @('header', 'status')) { $ui.Panels[$k].Invalidate($false) }
            }
        }
        [System.Windows.Forms.Application]::DoEvents()
    } catch { Add-Err 'Set-Controls' $_ }
}

function Invoke-UiAction {
    param([string]$Text, [scriptblock]$Body)
    if ($script:Mon.Busy) { return }
    $script:Mon.Busy = $true
    try {
        Set-Controls $false $Text
        & $Body
    } catch {
        Write-Log ('Error: ' + $_.Exception.Message + ' @ ' + $_.ScriptStackTrace) 'ERROR'
        Show-Msg ('Something went wrong: ' + $_.Exception.Message + "`r`n`r`nDetails are in the log.") 'Error'
    } finally {
        Set-Controls $true ''
        $script:Mon.Busy = $false
    }
}

function Write-Results {
    param($Results, [string]$Heading)
    $fails = @(@($Results) | Where-Object { $_ -and (-not $_.Ok) })
    foreach ($x in @($Results)) {
        if (-not $x) { continue }
        $lvl = 'OK'
        $mark = 'done'
        if (-not $x.Ok) { $lvl = 'WARN'; $mark = 'PROBLEM' }
        Write-Log ('{0} - {1} [{2}]: {3}' -f $Heading, $x.Step, $mark, $x.Msg) $lvl
    }
    return $fails
}

function Register-UiEvents {
    $ui = $script:Ui

    $ui.BtnOn.Add_Click({
        Invoke-UiAction 'ENGAGING' {
            $res = @(Enable-Shield) + @(Enable-Guards)
            $fails = @(Write-Results $res 'Engage')
            Update-View -KeepAlerts
            if ($fails.Count -gt 0) {
                $t = @($fails | ForEach-Object { '- ' + [string]$_.Step + ': ' + [string]$_.Msg }) -join "`r`n"
                Show-Msg ("Some protections could not be applied:`r`n`r`n" + $t) 'Warning'
            }
        }
    })

    $ui.BtnOff.Add_Click({
        if (-not (Confirm-Msg "Disengage the Shield and put your previous settings back?`r`n`r`nDo this when you are back on a network you trust.")) { return }
        Invoke-UiAction 'DISENGAGING' {
            $res = @(Disable-Guards) + @(Disable-Shield)
            $fails = @(Write-Results $res 'Disengage')
            Update-View -KeepAlerts
            if ($fails.Count -gt 0) {
                $t = @($fails | ForEach-Object { '- ' + [string]$_.Step + ': ' + [string]$_.Msg }) -join "`r`n"
                Show-Msg ("Some settings could not be restored:`r`n`r`n" + $t) 'Warning'
            }
        }
    })

    $ui.BtnDns.Add_Click({
        Invoke-UiAction 'SWITCHING DNS' {
            $st = Get-State
            $r = $null
            if ($st.Dns -and $st.Dns.Active) { $r = Disable-SecureDns } else { $r = Enable-SecureDns }
            $lvl = 'OK'
            if (-not $r.Ok) { $lvl = 'WARN' }
            Write-Log ('Encrypted DNS: ' + [string]$r.Msg) $lvl
            Update-View -KeepAlerts
            if (-not $r.Ok) { Show-Msg ([string]$r.Msg) 'Warning' }
        }
    })

    $ui.BtnScan.Add_Click({
        Invoke-UiAction 'SCANNING' {
            Write-Log 'Re-scan requested: alerts cleared, new baseline taken.'
            Update-View
        }
    })

    $ui.BtnDisc.Add_Click({
        Invoke-UiAction 'DISCONNECTING' {
            $r = Invoke-Native -File $script:Netsh -Arguments 'wlan disconnect'
            if ($r.ExitCode -eq 0) { Write-Log 'Wi-Fi disconnected on request.' } else { Write-Log ('Could not disconnect Wi-Fi: ' + ([string]$r.StdOut).Trim()) 'WARN' }
            Start-Sleep -Milliseconds 800
            Update-View -KeepAlerts
        }
    })

    $ui.BtnLog.Add_Click({
        try { Start-Process -FilePath $script:Notepad -ArgumentList ('"{0}"' -f $script:LogFile) } catch { Show-Msg ('The log is at ' + $script:LogFile) }
    })
    $ui.BtnHelp.Add_Click({
        try { Start-Process -FilePath $script:Notepad -ArgumentList ('"{0}"' -f (Join-Path $script:AppDir 'README.txt')) } catch { }
    })

    $ui.BtnMin.Add_Click({ $script:Ui.Form.WindowState = [System.Windows.Forms.FormWindowState]::Minimized })
    $ui.BtnClose.Add_Click({ $script:Ui.Form.Close() })

    # drag the window by its header
    $hdr = $ui.Panels['header']
    $hdr.Add_MouseDown({
        param($s, $e)
        if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { $script:Drag = @{ On = $true; X = $e.X; Y = $e.Y } }
    })
    $hdr.Add_MouseMove({
        param($s, $e)
        if ($script:Drag.On) {
            $pos = [System.Windows.Forms.Control]::MousePosition
            $script:Ui.Form.Location = New-Object System.Drawing.Point(($pos.X - $script:Drag.X - 1), ($pos.Y - $script:Drag.Y - 1))
        }
    })
    $hdr.Add_MouseUp({ $script:Drag.On = $false })

    $ui.Timer.Add_Tick({ Invoke-MonitorTick })
    $ui.Clock.Add_Tick({
        try { $script:Ui.Panels['header'].Invalidate($false) } catch { }
        try {
            if (-not $script:Mon.Busy) {
                Invoke-TrafficTick
                $script:Ui.Panels['lan'].Invalidate($false)
            }
        } catch { Add-Err 'Clock.traffic' $_ }
    })

    $ui.Form.Add_Shown({
        if ($script:PreviewMode) { return }
        Write-Log ('Nicell Shield {0} started.' -f $script:AppVersion)
        Invoke-UiAction 'SCANNING' { Update-View }
        $script:Ui.Timer.Start()
        $script:Ui.Clock.Start()
    })

    $ui.Form.Add_FormClosing({
        param($s, $e)
        try {
            $st = Get-State
            if ($st.Dns -and $st.Dns.Active) {
                $ok = $true
                if ([string]$e.CloseReason -eq 'UserClosing') {
                    $ok = Confirm-Msg "Encrypted DNS only works while Nicell Shield is open, so closing will switch it off and return to this network's own DNS.`r`n`r`nFirewall and password protections stay on.`r`n`r`nClose anyway? (Choose No and minimise the window instead to keep it running.)"
                }
                if (-not $ok) {
                    $e.Cancel = $true
                    return
                }
                $script:Ui.Timer.Stop()
                $r = Disable-SecureDns
                Write-Log ('Closing - encrypted DNS: ' + [string]$r.Msg)
            }
            $script:Ui.Timer.Stop()
            $script:Ui.Clock.Stop()
            Stop-BleWatch
            Stop-TrafficWatch
            $script:FeedSink = $null
            Write-Log 'Nicell Shield closed.'
        } catch { Add-Err 'FormClosing' $_ }
    })

    $ui.Form.Add_FormClosed({
        try {
            $script:Ui.Tray.Visible = $false
            $script:Ui.Tray.Dispose()
        } catch { }
    })
}

# Shows the window briefly and saves exactly what is on screen (used by the self-test).
function Save-UiPreview {
    param([string]$Path)
    $f = $script:Ui.Form
    $script:PreviewMode = $true
    $f.TopMost = $true
    $f.Show()
    for ($i = 0; $i -lt 6; $i++) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 120
    }
    $f.Refresh()
    [System.Windows.Forms.Application]::DoEvents()
    $bmp = New-Object System.Drawing.Bitmap($f.Width, $f.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($f.Location, (New-Object System.Drawing.Point(0, 0)), $f.Size)
    $g.Dispose()
    $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $f.TopMost = $false
    $f.Hide()
    $script:PreviewMode = $false
}

function Start-App {
    $is32on64 = ([System.Environment]::Is64BitOperatingSystem -and -not [System.Environment]::Is64BitProcess)
    if ((-not (Test-IsAdmin)) -or $is32on64) {
        try {
            $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"{0}"' -f $script:ScriptPath))
            Start-Process -FilePath (Get-PsExe) -ArgumentList $argList -Verb RunAs -ErrorAction Stop
        } catch {
            Show-Msg 'Nicell Shield needs administrator rights to change firewall and network settings. It was not started and nothing was changed.' 'Warning'
        }
        return
    }

    Initialize-Log
    $got = $false
    try {
        $script:Mutex = New-Object System.Threading.Mutex($false, 'Global\WiFiShield_App')
        try { $got = $script:Mutex.WaitOne(0, $false) } catch [System.Threading.AbandonedMutexException] { $got = $true }
    } catch { $got = $true }
    if (-not $got) {
        Show-Msg 'Nicell Shield (or the older WiFi Shield) is already running - look for it on the taskbar and close it first.'
        return
    }

    try {
        Initialize-Ui
        Register-UiEvents
        [System.Windows.Forms.Application]::Run($script:Ui.Form)
    } finally {
        try { Stop-BleWatch } catch { }
        try { Stop-TrafficWatch } catch { }
        try { if ($script:Mutex) { $script:Mutex.ReleaseMutex() } } catch { }
    }
}
