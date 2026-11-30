# Nicell Shield - scan orchestration, threat detectors, alerts and the live monitor loop.

$script:Mon = @{ Baseline = $null; PrevBase = $null; PrevAt = $null; Alerts = @{}; Tick = 0; Busy = $false; DnsFail = 0; Drops = @(); KbBase = $null; BtBase = $null; BleWin = @(); FloodRuns = 0; SsidSeen = @{} }
$script:Feed = @{ Link = $null; Dhcp = @{ Server = ''; Domain = ''; Ip = '' }; Lan = @(); Ports = @(); BtRadio = 'Unknown'; BtPaired = @(); BtRows = @(); Wifi = @(); WifiRows = @(); WifiFind = $null; Keyboards = @(); Canary = $null; Upgrade = $null }
$script:Modules = @()
$script:DohOk = $null
$script:DetScan = @{}
$script:NetKeys = @('arp', 'twin', 'dhcp', 'dns', 'tls', 'strip', 'routes', 'rogueap', 'deauth', 'scan')

$script:DetDefs = @(
    @{ Key = 'arp';       Name = 'ARP spoofing';                  Why = 'An attacker tells your laptop "I am the router" so everything you send passes through their device. The giveaway is the router hardware address changing, or a second device claiming it.' },
    @{ Key = 'twin';      Name = 'Evil twin hotspot';             Why = 'A cloned hotspot uses the same network name on different hardware. If your laptop hops onto it, the attacker owns your connection.' },
    @{ Key = 'dhcp';      Name = 'Rogue DHCP / router swap';      Why = 'A rogue device can hand out its own router and DNS addresses. A router address that changes while the Wi-Fi name stays the same is the sign.' },
    @{ Key = 'dns';       Name = 'DNS hijack';                    Why = 'DNS turns names into addresses. If the network forges the answers, a site name you trust can lead to a fake copy built to take your password.' },
    @{ Key = 'tls';       Name = 'HTTPS interception';            Why = 'A fake certificate in the path means someone is impersonating secure sites. Never continue past a certificate warning on public Wi-Fi.' },
    @{ Key = 'strip';     Name = 'SSL stripping';                 Why = 'The attacker quietly downgrades sites from HTTPS to plain HTTP so a password you type travels unencrypted. HTTPS-only browsers defeat this.' },
    @{ Key = 'routes';    Name = 'VPN bypass routes';             Why = 'A hostile network can push routes to your laptop (DHCP option 121, "TunnelVision") that pull traffic out of a VPN tunnel.' },
    @{ Key = 'proxy';     Name = 'Proxy hijack';                  Why = 'A proxy you did not set means your web traffic is being routed through someone else.' },
    @{ Key = 'deauth';    Name = 'Forced disconnects (deauth)';   Why = 'Attackers kick laptops off the real hotspot so they reconnect to a cloned one. Repeated drops in a short time can be that - or just weak signal.' },
    @{ Key = 'rogueap';   Name = 'Attack hardware on Wi-Fi';      Why = 'Wi-Fi Pineapples, ESP32 Marauders and similar tools often announce themselves in the network names they broadcast, or flood the air with fake names.' },
    @{ Key = 'scan';      Name = 'Port scan / probing';           Why = 'Before attacking a PC, a hostile device knocks on many of its network ports to see which are open. With the Shield on, Windows Firewall drops those knocks before anything can answer, so there is nothing to find; this detector counts the attempts that do get through when the firewall is not blocking.' },
    @{ Key = 'flipper';   Name = 'Flipper Zero / attack tools';   Why = 'A Flipper Zero in Bluetooth range announces itself by name and service ID. On its own it is harmless; it matters when it starts spamming or posing as a keyboard.' },
    @{ Key = 'blespam';   Name = 'Bluetooth pop-up spam';         Why = 'Tools like the Flipper Zero flood the air with fake pairing adverts so phones and laptops throw up endless "connect this device?" pop-ups. Never accept one you did not start.' },
    @{ Key = 'bthid';     Name = 'Rogue Bluetooth keyboard';      Why = 'BadUSB over Bluetooth (BadKB): a device poses as a keyboard, and if you accept the pairing it types commands into your laptop at machine speed.' },
    @{ Key = 'newkbd';    Name = 'New keyboard attached';         Why = 'BadUSB: a gadget that looks like a cable or memory stick but registers as a keyboard and types commands. Any keyboard that appears without you plugging one in is suspect.' },
    @{ Key = 'btpair';    Name = 'New Bluetooth pairing';         Why = 'A device you did not add appearing in your paired list means something was accepted on your behalf, or by mistake.' },
    @{ Key = 'integrity'; Name = 'Shield tampering';              Why = 'Something switched one of the protections off after the Shield was engaged.' }
)

# ----------------------------------------------------------------------------
# Alerts and detector state
# ----------------------------------------------------------------------------
function Add-Alert {
    param([string]$Key, [string]$Severity, [string]$Title, [string]$Text)
    # Same alert again (only the live numbers in the text differ): refresh the detail, no new log line, toast or sound.
    $sig = $Severity + '|' + $Title
    if ($script:Mon.Alerts.ContainsKey($Key) -and ($script:Mon.Alerts[$Key].Sig -eq $sig)) {
        $script:Mon.Alerts[$Key].Text = $Text
        return
    }
    $script:Mon.Alerts[$Key] = @{ Sig = $sig; Severity = $Severity; Title = $Title; Text = $Text; At = (Get-Date) }
    $lvl = 'ALERT'
    if ($Severity -eq 'NOTE') { $lvl = 'WATCH' }
    Write-Log ($Title + ': ' + $Text) $lvl
    if ($Severity -ne 'NOTE') {
        try {
            $ui = $script:Ui
            if ($ui.Tray) {
                $tipIcon = [System.Windows.Forms.ToolTipIcon]::Warning
                if ($Severity -eq 'CRIT') { $tipIcon = [System.Windows.Forms.ToolTipIcon]::Error }
                $tipText = $Text
                if ($tipText.Length -gt 240) { $tipText = $tipText.Substring(0, 240) + '...' }
                $ui.Tray.ShowBalloonTip(10000, ('Nicell Shield - ' + $Title), $tipText, $tipIcon)
            }
            [System.Media.SystemSounds]::Exclamation.Play()
            if (($Severity -eq 'CRIT') -and $ui.Form) {
                if ($ui.Form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) { $ui.Form.WindowState = [System.Windows.Forms.FormWindowState]::Normal }
                $ui.Form.Activate()
            }
        } catch { Add-Err 'Add-Alert.ui' $_ }
    }
    Update-Banner
}

function Clear-Alert {
    param([string]$Key)
    if ($script:Mon.Alerts.ContainsKey($Key)) {
        $script:Mon.Alerts.Remove($Key)
        Update-Banner
    }
}

function Test-AlertSeverity {
    param([string]$Key, [string]$Severity)
    return [bool]($script:Mon.Alerts.ContainsKey($Key) -and ([string]$script:Mon.Alerts[$Key].Severity -eq $Severity))
}

# Windows' own view of whether this network reaches the internet. On a login-page (captive portal) network it does not,
# and the DNS / HTTPS tampering tests would misfire, so they only run when this is true.
function Test-InternetOpen {
    param($IfIndex)
    if (-not $IfIndex) { return $false }
    try {
        $p = Get-NetConnectionProfile -InterfaceIndex ([int]$IfIndex) -ErrorAction Stop | Select-Object -First 1
        if (-not $p) { return $false }
        return [bool](([string]$p.IPv4Connectivity -eq 'Internet') -or ([string]$p.IPv6Connectivity -eq 'Internet'))
    } catch {
        Add-Err 'Test-InternetOpen' $_
        return $false
    }
}

function Get-TwinOuis {
    $f = $script:Feed.WifiFind
    if (-not $f) { return @() }
    return @(@($f.SameMacs) | Where-Object { $_ -and (([string]$_).Length -ge 8) } | ForEach-Object { ([string]$_).Substring(0, 8) } | Select-Object -Unique)
}

# Marks the three Bluetooth detectors OFF (and drops their alerts) whenever the scanner is not running.
function Set-BleDetectorState {
    $keys = @('flipper', 'blespam', 'bthid')
    if ($script:Ble.Mode -ne 'events') {
        $why = 'Bluetooth scanning is not running'
        if ($script:Feed.BtRadio -eq 'Off') { $why = 'Bluetooth is switched off (the safest setting in public)' }
        elseif ($script:Feed.BtRadio -eq 'Absent') { $why = 'This PC has no Bluetooth radio' }
        elseif ($script:Ble.Note) { $why = 'Bluetooth scanning is unavailable on this PC: ' + [string]$script:Ble.Note }
        foreach ($k in $keys) {
            Set-DetScan $k 'OFF' ($why + '.')
            if ($script:Mon.Alerts.ContainsKey($k)) { $script:Mon.Alerts.Remove($k) }
        }
    } else {
        foreach ($k in $keys) {
            if ($script:DetScan.ContainsKey($k) -and ([string]$script:DetScan[$k].State -eq 'OFF')) { $script:DetScan.Remove($k) }
        }
    }
}

# Bluetooth can be switched off and on while the app runs: follow it.
function Update-BtRadio {
    $r = Get-BtRadioState
    if ($r -eq 'Unknown') { return }
    $script:Feed.BtRadio = $r
    if (($r -eq 'On') -and ($script:Ble.Mode -ne 'events')) { Start-BleWatch }
    if (($r -ne 'On') -and ($script:Ble.Mode -eq 'events')) { Stop-BleWatch }
    Set-BleDetectorState
}

function Set-DetScan {
    param([string]$Key, [string]$State, [string]$Detail)
    $script:DetScan[$Key] = @{ State = $State; Detail = $Detail }
}

# What the detector panel shows: the live alert if there is one, otherwise the result of the last scan.
function Get-DetView {
    $rows = @()
    foreach ($d in $script:DetDefs) {
        $k = [string]$d.Key
        $state = 'CLEAR'
        $detail = 'Watching. Nothing seen.'
        if ($script:DetScan.ContainsKey($k)) {
            $state = [string]$script:DetScan[$k].State
            $detail = [string]$script:DetScan[$k].Detail
        }
        if ($script:Mon.Alerts.ContainsKey($k)) {
            $a = $script:Mon.Alerts[$k]
            $detail = [string]$a.Text
            if ($a.Severity -eq 'CRIT') { $state = 'ALERT' }
            elseif ($a.Severity -eq 'WARN') { $state = 'ALERT' }
            else { $state = 'WATCH' }
        }
        $rows += @{ Key = $k; Name = [string]$d.Name; State = $state; Detail = $detail; Why = [string]$d.Why }
    }
    return $rows
}

function Get-Proximity {
    param([int]$Rssi)
    if ($Rssi -ge -55) { return 'very close' }
    if ($Rssi -ge -72) { return 'nearby' }
    return 'further away'
}

# ----------------------------------------------------------------------------
# Protection modules (the tiles) and the protection score
# ----------------------------------------------------------------------------
function Find-Row {
    param($Rows, [string]$Name)
    foreach ($r in @($Rows)) { if ($r -and ([string]$r.Name -eq $Name)) { return $r } }
    return $null
}

function Add-Module {
    param($List, [string]$Key, [string]$Name, [string]$State, [int]$Weight, [string]$Detail, [string]$Why)
    [void]$List.Add(@{ Key = $Key; Name = $Name; State = $State; Weight = $Weight; Detail = $Detail; Why = $Why })
}

function ConvertTo-ModState {
    param($Row)
    if (-not $Row) { return 'N/A' }
    if ([string]$Row.Status -eq 'OK') { return 'ON' }
    if ([string]$Row.Status -eq 'INFO') { return 'N/A' }
    return 'OFF'
}

function Get-Modules {
    param($Audit, $Guard)
    $m = New-Object System.Collections.ArrayList
    $rows = $Audit.Rows
    $map = @(
        @('fw',     'FIREWALL',           'Windows Firewall',            12),
        @('public', 'PUBLIC PROFILE',     'Network type',                10),
        @('inbound','INBOUND BLOCK',      'Incoming connections',        12),
        @('leak',   'LAN LEAK BLOCK',     'Leaky LAN protocols',         12),
        @('wpad',   'PROXY DISCOVERY OFF','Proxy auto-discovery (WPAD)',  6),
        @('join',   'AUTO-JOIN LOCK',     'Auto-join of open networks',   6)
    )
    foreach ($x in $map) {
        $r = Find-Row $rows $x[2]
        $st = ConvertTo-ModState $r
        if (($x[0] -eq 'public') -and (-not $r)) { $st = 'N/A' }
        $det = ''
        $why = ''
        if ($r) { $det = [string]$r.Detail; $why = [string]$r.Why }
        Add-Module $m $x[0] $x[1] $st $x[3] $det $why
    }

    $pwWhy = 'Password Guard closes the ways someone on the same Wi-Fi can get at a password or its hash.'
    $st = 'OFF'
    if ($Guard.ClearAuth) { $st = 'ON' }
    Add-Module $m 'clear' 'CLEAR-TEXT LOGIN BLOCK' $st 6 'FTP, Telnet, POP3, IMAP, SMTP 25 and LDAP send passwords unencrypted. When ON they cannot leave over public Wi-Fi.' $pwWhy
    $st = 'OFF'
    if ($Guard.SilentLogonOff) { $st = 'ON' }
    Add-Module $m 'logon' 'SILENT LOGON LOCK' $st 6 'When ON, Windows asks before sending your Windows login to a web server instead of doing it silently.' 'On hostile Wi-Fi an attacker can point your browser at a fake internal server; Windows would otherwise hand over a hash of your password without asking.'
    $st = 'OFF'
    if ($Guard.HttpsOk) { $st = 'ON' }
    $bl = @(@($Guard.Browsers) | Where-Object { $_ } | ForEach-Object { $s2 = 'off'; if ($_.On) { $s2 = 'on' }; ('{0} {1}' -f $_.Name, $s2) }) -join ', '
    if (-not $bl) { $bl = 'no supported browser found' }
    Add-Module $m 'https' 'HTTPS-ONLY BROWSERS' $st 8 ('Browsers insist on HTTPS and warn before any plain-HTTP page: ' + $bl + '.') 'SSL stripping only works if the browser is willing to fall back to plain HTTP. Forcing HTTPS removes that option.'
    $st = 'OFF'
    if ($Guard.Items['WebDav']) { $st = 'ON' }
    Add-Module $m 'webdav' 'WEBDAV LOCK' $st 2 ('Windows WebDAV client: ' + [string]$Guard.WebDav + '.') 'The WebDAV client will sign in to servers automatically, which makes it another channel for stealing a password hash.'
    $st = 'OFF'
    if ($Guard.SwiftPairOff) { $st = 'ON' }
    Add-Module $m 'swift' 'SWIFT PAIR LOCK' $st 4 'When ON, Windows no longer pops up "pair this device?" for Bluetooth gadgets that happen to be nearby.' 'Pairing pop-ups are how Bluetooth spam tools and fake keyboards get in front of you. No pop-up, no accidental yes.'

    $r = Find-Row $rows 'DNS lookups'
    $st = 'OFF'
    if ($null -eq $script:DohOk) { $script:DohOk = [bool](Test-DohSupported) }
    if ($Audit.DnsOn) { $st = 'ON' } elseif ((-not $r) -or (-not $script:DohOk)) { $st = 'N/A' }
    $det = ''
    $why = ''
    if ($r) { $det = [string]$r.Detail; $why = [string]$r.Why }
    Add-Module $m 'dns' 'SECURE DNS' $st 8 $det $why

    $r = Find-Row $rows 'VPN'
    $st = 'OFF'
    if ($Audit.Vpn.FullTunnel) { $st = 'ON' }
    $det = ''
    $why = ''
    if ($r) { $det = [string]$r.Detail; $why = [string]$r.Why }
    Add-Module $m 'vpn' 'VPN TUNNEL' $st 8 $det $why

    $r = Find-Row $rows 'Antivirus'
    $det = ''
    $why = ''
    if ($r) { $det = [string]$r.Detail; $why = [string]$r.Why }
    Add-Module $m 'av' 'ANTIVIRUS' (ConvertTo-ModState $r) 0 $det $why
    return $m.ToArray()
}

function Get-Score {
    $have = 0
    $total = 0
    foreach ($x in @($script:Modules)) {
        if (-not $x) { continue }
        $w = [int]$x.Weight
        if ($x.State -eq 'N/A') { continue }
        $total += $w
        if ($x.State -eq 'ON') { $have += $w }
    }
    if ($total -le 0) { return 0 }
    return [int][Math]::Round(100.0 * $have / $total)
}

function Test-Armed {
    if (-not $script:Last) { return $false }
    return [bool]($script:Last.Audit.Info.CoreAll -and $script:Last.Guard.All)
}

# ----------------------------------------------------------------------------
# Baseline + full scan
# ----------------------------------------------------------------------------
function Reset-Baseline {
    param($Ctx, [switch]$KeepAlerts)
    $script:Mon.Baseline = $null
    $script:Mon.DnsFail = 0
    if (-not $KeepAlerts) { $script:Mon.Alerts = @{} }
    if (-not $Ctx.IfIndex) { return }
    $st = Get-NetState -IfIndex $Ctx.IfIndex
    $script:Mon.Baseline = @{
        IfIndex      = [int]$Ctx.IfIndex
        Ssid         = [string]$Ctx.Link.Ssid
        Bssid        = [string]$Ctx.Link.Bssid
        Gateway      = [string]$st.Gateway
        GatewayMac   = [string]$st.GatewayMac
        SharedMacIps = @($st.SharedMacIps)
        Dns          = [string]$st.Dns
        Routes       = @($st.Routes)
        Proxy        = [string](Get-ProxyState).Text
        Dhcp         = [string]$script:Feed.Dhcp.Server
        TwinOuis     = @(Get-TwinOuis)
        Age          = 0
    }
}

function Update-WifiDetectors {
    $f = $script:Feed.WifiFind
    if ($f) {
        if (@($f.Clones).Count -gt 0) {
            Set-DetScan 'twin' 'WATCH' ("Your network name is also being broadcast by different hardware: {0}. On a train or in a big venue that can be a second legitimate router; it is also exactly what a cloned hotspot looks like." -f (@($f.Clones | Select-Object -First 3) -join ', '))
        } elseif ($f.SecMismatch) {
            Set-DetScan 'twin' 'WATCH' ('The same network name is also offered with different security ({0}). Mixed security under one name is a common evil-twin trick.' -f $f.SecMismatch)
        } elseif ([int]$f.SameNameAps -gt 0) {
            Set-DetScan 'twin' 'CLEAR' ('{0} access point(s) carry this network name, all from the same hardware family.' -f $f.SameNameAps)
        }
        if (@($f.Tools).Count -gt 0) {
            Set-DetScan 'rogueap' 'WATCH' ('Network names that look like attack tools are in range: {0}.' -f (@($f.Tools | Select-Object -First 4) -join ', '))
        } else {
            Set-DetScan 'rogueap' 'CLEAR' ('{0} networks in range, none named like a known attack tool.' -f $f.Total)
        }
    }
}

function Update-CanaryDetectors {
    $c = $script:Feed.Canary
    if ($c) {
        if ($c.State -eq 'forged') { Set-DetScan 'dns' 'ALERT' ('DNS answers are being forged: {0}. Do not log in to anything on this network.' -f $c.Detail) }
        elseif ($c.State -eq 'clean') { Set-DetScan 'dns' 'CLEAR' 'Test lookups returned the genuine addresses.' }
    }
    $u = $script:Feed.Upgrade
    if ($u) {
        if ($u.State -eq 'stripped') { Set-DetScan 'strip' 'ALERT' ('Sites that always redirect to HTTPS are being served over plain HTTP ({0}). Encryption is being stripped on this network.' -f $u.Detail) }
        elseif ($u.State -eq 'clean') { Set-DetScan 'strip' 'CLEAR' 'Test sites still redirect plain HTTP to HTTPS.' }
    }
}

function Update-ScanDetectors {
    $script:DetScan = @{}
    $last = $script:Last
    if (-not $last) { return }
    $net = $last.Audit.Net
    $rows = $last.Audit.Rows
    Set-BleDetectorState
    Set-DetScan 'newkbd' 'CLEAR' ('{0} keyboard(s) known. Any new one raises an alert.' -f @($script:Feed.Keyboards).Count)
    Set-DetScan 'btpair' 'CLEAR' ('{0} paired Bluetooth device(s) known. Any new pairing raises an alert.' -f @($script:Feed.BtPaired).Count)
    Update-TrafficDetector
    if (-not $last.Ctx.IfIndex) { return }

    if ($net.GatewayMac) {
        if (@($net.SharedMacIps).Count -gt 0) {
            Set-DetScan 'arp' 'WATCH' ('Router {0} is at {1}, and {2} other address(es) claim the same hardware address. Some hotspots do this on purpose; it is also what ARP spoofing looks like.' -f $net.Gateway, $net.GatewayMac, @($net.SharedMacIps).Count)
        } else {
            Set-DetScan 'arp' 'CLEAR' ('Router {0} is at {1}; nothing else claims that address.' -f $net.Gateway, $net.GatewayMac)
        }
    }
    Update-WifiDetectors
    if ($last.Ctx.IsWifi -and (-not [string]$last.Ctx.Link.Bssid)) {
        Set-DetScan 'twin' 'OFF' 'Windows is hiding the access-point address (Location services are off), so a cloned hotspot cannot be told apart from the real one. Turn Location services on in Windows Settings to watch for them.'
    }
    Update-CanaryDetectors
    $r = Find-Row $rows 'Internet path check'
    if ($r) {
        if ([string]$r.Status -eq 'RISK') { Set-DetScan 'tls' 'ALERT' ([string]$r.Detail) }
        elseif ([string]$r.Status -eq 'OK') { Set-DetScan 'tls' 'CLEAR' ([string]$r.Detail) }
        else { Set-DetScan 'tls' 'WATCH' ([string]$r.Detail) }
    }
    $r = Find-Row $rows 'Routes from the network'
    if ($r) {
        if ([string]$r.Status -eq 'WARNING') { Set-DetScan 'routes' 'WATCH' ([string]$r.Detail) } else { Set-DetScan 'routes' 'CLEAR' ([string]$r.Detail) }
    }
    $r = Find-Row $rows 'Proxy settings'
    if ($r) {
        if ([string]$r.Status -eq 'WARNING') { Set-DetScan 'proxy' 'WATCH' ([string]$r.Detail) } else { Set-DetScan 'proxy' 'CLEAR' ([string]$r.Detail) }
    }
    if ($script:Feed.Dhcp.Server) { Set-DetScan 'dhcp' 'CLEAR' ('Addresses are handed out by {0}; router is {1}.' -f $script:Feed.Dhcp.Server, $net.Gateway) }
}

# Full scan + refresh of everything on screen.
function Update-View {
    param([switch]$KeepAlerts)
    $ctx = Get-Context
    $state = Get-State
    $audit = Get-Audit -Ctx $ctx -State $state
    $guard = Get-GuardInfo
    $script:Last = @{ Ctx = $ctx; State = $state; Audit = $audit; Guard = $guard; At = (Get-Date) }

    $script:Feed.Link = $ctx.Link
    $script:Feed.Dhcp = Get-DhcpInfo ([string]$ctx.IfGuid)
    $script:Feed.Lan = @($audit.Net.Neighbors)
    $script:Feed.Ports = @(Get-ListeningPorts)
    $script:Feed.BtRadio = Get-BtRadioState
    $script:Feed.BtPaired = @(Get-BtPaired)
    $kb = @(Get-Keyboards)
    if ($kb.Count -gt 0) { $script:Feed.Keyboards = $kb }
    $script:Feed.Wifi = @()
    $script:Feed.WifiRows = @()
    $script:Feed.WifiFind = $null
    $script:Feed.Canary = $null
    $script:Feed.Upgrade = $null
    if ($ctx.IfIndex) {
        if ($ctx.IsWifi) { Update-WifiFeed -Ctx $ctx }
        # tampering tests only make sense once the network really reaches the internet (not on a login page)
        $open = $false
        if ($ctx.Profile) { $open = [bool](([string]$ctx.Profile.IPv4Connectivity -eq 'Internet') -or ([string]$ctx.Profile.IPv6Connectivity -eq 'Internet')) }
        if ($open) {
            $script:Feed.Canary = Test-DnsCanary
            $script:Feed.Upgrade = Test-HttpsUpgrade
        }
    }
    if (($script:Feed.BtRadio -eq 'On') -and ($script:Ble.Mode -ne 'events')) { Start-BleWatch }
    if (($script:Feed.BtRadio -ne 'On') -and ($script:Feed.BtRadio -ne 'Unknown') -and ($script:Ble.Mode -eq 'events')) { Stop-BleWatch }
    Start-TrafficWatch -Ctx $ctx
    Restore-PendingCategory -Ctx $ctx -State $state

    $script:Modules = @(Get-Modules -Audit $audit -Guard $guard)
    Reset-Baseline -Ctx $ctx -KeepAlerts:$KeepAlerts
    Update-ScanDetectors
    Update-Banner
    Update-Panels
}

function Invoke-Rescan {
    param([switch]$KeepAlerts)
    Set-Controls $false 'SCANNING'
    try { Update-View -KeepAlerts:$KeepAlerts } finally { Set-Controls $true '' }
}

# ----------------------------------------------------------------------------
# Feed updaters used by the monitor
# ----------------------------------------------------------------------------
function Update-WifiFeed {
    param($Ctx)
    $nets = @(Get-WifiNearby)
    if ($nets.Count -eq 0) { return }
    $script:Feed.Wifi = $nets
    $script:Feed.WifiFind = Get-WifiFindings -Nets $nets -Ctx $Ctx
    $script:Feed.WifiRows = @(Get-WifiRadarRows -Nets $nets -Ctx $Ctx)
    # a burst of brand-new network names is what beacon spam looks like
    $fresh = 0
    foreach ($n in $nets) {
        $nm = [string]$n.Ssid
        if ($nm -and (-not $script:Mon.SsidSeen.ContainsKey($nm))) { $script:Mon.SsidSeen[$nm] = 1; $fresh++ }
    }
    if ($script:Mon.SsidSeen.Count -gt 2000) { $script:Mon.SsidSeen = @{} }
    $script:Mon.FreshSsids = $fresh
}

function Update-KeyboardFeed {
    $now = @(Get-Keyboards)
    if ($now.Count -eq 0) { return }
    $script:Feed.Keyboards = $now
    if ($null -eq $script:Mon.KbBase) {
        $script:Mon.KbBase = @($now | ForEach-Object { [string]$_.Id })
        return
    }
    foreach ($k in $now) {
        $id = [string]$k.Id
        if ($script:Mon.KbBase -contains $id) { continue }
        $script:Mon.KbBase = @($script:Mon.KbBase) + $id
        $what = [string]$k.Bus
        if ($k.VidPid) { $what += ' ' + [string]$k.VidPid }
        if ($k.Suspicious) {
            Add-Alert 'newkbd' 'CRIT' 'Keystroke-injection device' ('A new keyboard appeared ({0}) and it identifies as a hobbyist microcontroller board - the hardware BadUSB gadgets are built from. If you did not plug in a keyboard, unplug whatever you just connected and lock the screen.' -f $what)
        } elseif ($k.Bus -match 'Bluetooth') {
            Add-Alert 'newkbd' 'CRIT' 'New Bluetooth keyboard' ('A Bluetooth keyboard has just connected to this laptop ({0}). If you did not pair one, remove it now in Settings > Bluetooth & devices: a rogue keyboard can type commands.' -f [string]$k.Name)
        } else {
            Add-Alert 'newkbd' 'WARN' 'New keyboard attached' ('A new keyboard appeared ({0}). If you did not plug one in, the device you just connected is pretending to be a keyboard (BadUSB). Unplug it.' -f $what)
        }
    }
}

function Update-BtPairedFeed {
    $now = @(Get-BtPaired)
    if (-not $script:BtPairedOk) { return }
    $script:Feed.BtPaired = $now
    if ($null -eq $script:Mon.BtBase) {
        $script:Mon.BtBase = @($now | ForEach-Object { [string]$_.Id })
        return
    }
    foreach ($d in $now) {
        $id = [string]$d.Id
        if ($script:Mon.BtBase -contains $id) { continue }
        $script:Mon.BtBase = @($script:Mon.BtBase) + $id
        Add-Alert 'btpair' 'WARN' 'New Bluetooth pairing' ("'{0}' was just paired with this laptop. If that was not you, remove it in Settings > Bluetooth & devices." -f [string]$d.Name)
    }
}

function Update-BleFeed {
    if ($script:Ble.Mode -eq 'events') {
        try {
            if ($script:Ble.Listener -and ([string]$script:Ble.Listener.Status -eq 'Aborted')) {
                $why = [string]$script:Ble.Listener.StopReason
                Stop-BleWatch
                $script:Ble.Note = 'Windows stopped the scan (Bluetooth was switched off or is blocked for desktop apps)'
                if ($why -and ($why -ne 'Success')) { $script:Ble.Note += (' [' + $why + ']') }
                Set-BleDetectorState
            }
        } catch { Add-Err 'Update-BleFeed.status' $_ }
    }
    if ($script:Ble.Mode -ne 'events') {
        $script:Feed.BtRows = @()
        return
    }
    $stat = Read-BleEvents
    $win = @($script:Mon.BleWin) + @($stat)
    if ($win.Count -gt 2) { $win = @($win | Select-Object -Last 2) }
    $script:Mon.BleWin = $win
    $newAll = 0
    $newPair = 0
    $newFast = 0
    foreach ($w in $win) { $newAll += [int]$w.NewAddrs; $newPair += [int]$w.NewPair; $newFast += [int]$w.NewFast }

    $paired = @(@($script:Feed.BtPaired) | Where-Object { $_ } | ForEach-Object { [string]$_.Addr })
    $script:Feed.BtRows = @(Get-BleRadarRows $paired)

    $now = Get-Date
    $recent = @($script:Ble.Devices.Values | Where-Object { $_ -and ($_.Last -gt $now.AddSeconds(-60)) })
    $tools = @($recent | Where-Object { $_.Tags.ContainsKey('FLIPPER') -or $_.Tags.ContainsKey('TOOL') } | Sort-Object { -1 * [int]$_.Rssi })
    $kbd = @($recent | Where-Object { $_.Tags.ContainsKey('KEYBOARD') -and ($paired -notcontains [string]$_.Addr) } | Sort-Object { -1 * [int]$_.Rssi })
    $swift = @($script:Ble.Devices.Values | Where-Object { $_ -and $_.Kinds.ContainsKey('swiftpair') -and ($_.Last -gt $now.AddSeconds(-30)) })

    if ($tools.Count -gt 0) {
        $t = $tools[0]
        $nm = [string]$t.Name
        if (-not $nm) { $nm = 'unnamed device' }
        $label = 'Attack tool nearby'
        if ($t.Tags.ContainsKey('FLIPPER')) { $label = 'Flipper Zero nearby' }
        Add-Alert 'flipper' 'WARN' $label ("'{0}' is in Bluetooth range ({1} dBm, {2}). It cannot touch this laptop unless you accept a pairing or plug it in - so do neither." -f $nm, $t.Rssi, (Get-Proximity ([int]$t.Rssi)))
    } else {
        Clear-Alert 'flipper'
    }

    $toolKbd = @($kbd | Where-Object { $_.Tags.ContainsKey('FLIPPER') -or $_.Tags.ContainsKey('TOOL') })
    if ($toolKbd.Count -gt 0) {
        $t = $toolKbd[0]
        Add-Alert 'bthid' 'CRIT' 'Bluetooth BadUSB device' ("'{0}' is advertising itself as a Bluetooth KEYBOARD ({1} dBm, {2}). That is a keystroke-injection attack waiting for someone to accept the pairing. Decline any pairing request, and check Settings > Bluetooth & devices for keyboards you did not add." -f [string]$t.Name, $t.Rssi, (Get-Proximity ([int]$t.Rssi)))
    } elseif ($kbd.Count -gt 0) {
        $t = $kbd[0]
        $nm = [string]$t.Name
        if (-not $nm) { $nm = 'an unnamed device' }
        $kind = "Usually someone else's keyboard looking for its owner"
        if ($nm -match '(?i)^(ELK-|MELK-|BLEDOM|LEDBLE|LEDnet|Triones|QHM-)') { $kind = 'Cheap LED light strips announce themselves this way, so this is most likely one of those' }
        Add-Alert 'bthid' 'NOTE' 'Bluetooth keyboard advertising' ("{0} is offering itself as a Bluetooth keyboard nearby ({1} dBm, {2}). {3} - but never accept a keyboard pairing you did not start." -f $nm, $t.Rssi, (Get-Proximity ([int]$t.Rssi)), $kind)
    } else {
        Clear-Alert 'bthid'
    }

    $flood = [bool]($newAll -ge 40)
    if ($flood) { $script:Mon.FloodRuns = [int]$script:Mon.FloodRuns + 1 } else { $script:Mon.FloodRuns = 0 }
    if ($swift.Count -ge 3) {
        Add-Alert 'blespam' 'WARN' 'Bluetooth pairing spam' ('{0} different devices are broadcasting Windows "Swift Pair" pairing adverts at once. That is a pop-up spam attack (Flipper Zero / ESP32). Ignore every pairing prompt.' -f $swift.Count)
    } elseif ($newPair -ge 12) {
        Add-Alert 'blespam' 'WARN' 'Bluetooth pairing spam' ('{0} brand-new devices sent Apple pairing pop-up adverts in the last few seconds. Someone nearby is running a Bluetooth spam tool.' -f $newPair)
    } elseif ($newFast -ge 6) {
        Add-Alert 'blespam' 'WARN' 'Bluetooth pairing spam' ('{0} brand-new devices sent Android Fast Pair adverts in the last few seconds. Someone nearby is running a Bluetooth spam tool.' -f $newFast)
    } elseif ([int]$script:Mon.FloodRuns -ge 2) {
        Add-Alert 'blespam' 'NOTE' 'Bluetooth advert flood' ('{0} never-seen-before Bluetooth devices appeared within seconds. That many at once is unusual and can be an advertising flood.' -f $newAll)
    } else {
        Clear-Alert 'blespam'
    }
}

# ----------------------------------------------------------------------------
# The monitor loop (every 5 seconds)
# ----------------------------------------------------------------------------
function Invoke-MonitorTick {
    if ($script:Mon.Busy) { return }
    $script:Mon.Busy = $true
    try {
        $script:Mon.Tick = [int]$script:Mon.Tick + 1
        $t = [int]$script:Mon.Tick

        Update-BleFeed
        if (($t % 3) -eq 1) { Update-KeyboardFeed }
        if (($t % 6) -eq 2) { Update-BtPairedFeed; Update-BtRadio }

        $b = $script:Mon.Baseline
        $ad = Get-ActiveAdapter
        if (-not $ad) {
            if ($b) {
                Write-Log 'Network disconnected.'
                $script:Mon.Drops = @($script:Mon.Drops) + (Get-Date)
                # keep what this network looked like, to compare when the connection comes back
                $script:Mon.PrevBase = $b
                $script:Mon.PrevAt = Get-Date
                Invoke-Rescan -KeepAlerts
            } else {
                Update-Panels
            }
            return
        }
        $ifIndex = [int]$ad.InterfaceIndex
        if (-not $b) {
            Write-Log 'Network connected - scanning it.'
            Invoke-Rescan -KeepAlerts
            # Knocked off and brought back onto different hardware under the same name is the classic evil-twin move.
            $pb = $script:Mon.PrevBase
            $nb = $script:Mon.Baseline
            $script:Mon.PrevBase = $null
            if ($pb -and $nb) {
                if ($pb.Ssid -and $nb.Ssid -and ([string]$pb.Ssid -eq [string]$nb.Ssid)) {
                    $recent = [bool]($script:Mon.PrevAt -and (((Get-Date) - $script:Mon.PrevAt).TotalMinutes -le 15))
                    $gwChanged = [bool]($pb.GatewayMac -and $nb.GatewayMac -and ([string]$pb.GatewayMac -ne [string]$nb.GatewayMac))
                    $apChanged = [bool]($pb.Bssid -and $nb.Bssid -and ([string]$pb.Bssid -ne [string]$nb.Bssid))
                    if ($recent -and $gwChanged -and $apChanged) {
                        Add-Alert 'twin' 'CRIT' 'Possible evil twin' ("The connection dropped and your PC came back onto '{0}' through a different access point ({1}) with different router hardware ({2} -> {3}). Being knocked off and brought back onto a clone looks exactly like this. If you did not move to another room or carriage, disconnect." -f [string]$nb.Ssid, [string]$nb.Bssid, [string]$pb.GatewayMac, [string]$nb.GatewayMac)
                    } elseif ($recent -and $gwChanged) {
                        Add-Alert 'arp' 'WARN' 'Router hardware changed after reconnecting' ("After the connection dropped, the router for '{0}' has a different hardware address ({1} -> {2}). That can be a second legitimate router, or someone standing in for it." -f [string]$nb.Ssid, [string]$pb.GatewayMac, [string]$nb.GatewayMac)
                    }
                } else {
                    # a different network: the last one's network alerts do not belong here
                    foreach ($k in $script:NetKeys) { if ($script:Mon.Alerts.ContainsKey($k)) { $script:Mon.Alerts.Remove($k) } }
                    Update-Banner
                }
            }
            $cut = (Get-Date).AddSeconds(-180)
            $script:Mon.Drops = @(@($script:Mon.Drops) | Where-Object { $_ -gt $cut })
            if (@($script:Mon.Drops).Count -ge 3) {
                Add-Alert 'deauth' 'WARN' 'Repeated disconnections' ('The Wi-Fi dropped {0} times in three minutes. Weak signal does that - so does an attacker knocking you off to push you onto a cloned hotspot. Check the network name and access point before you carry on.' -f @($script:Mon.Drops).Count)
            }
            return
        }
        $link = @{ Ssid = ''; Bssid = ''; Ok = $false; Error = ''; Signal = -1; Channel = 0; Radio = ''; Band = ''; Rx = ''; Tx = '' }
        $isWifi = Test-IsWifi $ad
        if ($isWifi) { $link = Get-WifiLink }
        $st = Get-NetState -IfIndex $ifIndex
        $b.Age = [int]$b.Age + 1
        $settling = ($b.Age -le 3)
        if ($link.Ssid) { $script:Feed.Link = $link }
        $script:Feed.Lan = @($st.Neighbors)

        # A different network altogether: start again.
        if (($b.IfIndex -ne $ifIndex) -or ($link.Ssid -and $b.Ssid -and ($link.Ssid -ne $b.Ssid))) {
            Write-Log ("Network changed to '{0}' - scanning it." -f [string]$link.Ssid)
            foreach ($k in $script:NetKeys) { if ($script:Mon.Alerts.ContainsKey($k)) { $script:Mon.Alerts.Remove($k) } }
            Invoke-Rescan -KeepAlerts
            return
        }
        if ($st.Gateway -and (-not $b.Gateway)) {
            Invoke-Rescan -KeepAlerts
            return
        }
        if ($st.Gateway -and $b.Gateway -and ($st.Gateway -ne $b.Gateway)) {
            Add-Alert 'dhcp' 'WARN' 'Router address changed' ('The router changed from {0} to {1} while the Wi-Fi name stayed the same. Either you moved to another hotspot with the same name, or a rogue device is handing out network settings. If you did not move, disconnect.' -f $b.Gateway, $st.Gateway)
            Invoke-Rescan -KeepAlerts
            return
        }

        # 1. Router hardware address
        $apMoved = [bool]($link.Bssid -and $b.Bssid -and ($link.Bssid -ne $b.Bssid))
        if ($st.GatewayMac -and $b.GatewayMac -and ($st.GatewayMac -ne $b.GatewayMac)) {
            if ($apMoved) {
                Add-Alert 'twin' 'CRIT' 'Possible evil twin' ('Your laptop moved to a different access point ({0}) AND the router hardware changed ({1} -> {2}) under the same Wi-Fi name. That is what a cloned hotspot looks like. If you did not walk to another carriage or room, disconnect now.' -f $link.Bssid, $b.GatewayMac, $st.GatewayMac)
            } elseif ($isWifi -and (-not $link.Bssid)) {
                # Windows is hiding the access point (Location services off), so a normal move between access points cannot be ruled out
                Add-Alert 'arp' 'WARN' 'Router hardware changed' ('The hardware address of the router {0} changed from {1} to {2}. Windows is hiding which access point you are on, so this may be an ordinary move between access points - or someone redirecting your traffic.' -f $st.Gateway, $b.GatewayMac, $st.GatewayMac)
            } else {
                Add-Alert 'arp' 'CRIT' 'Possible ARP spoofing' ('The hardware address of the router {0} changed from {1} to {2} while you stayed connected. Someone may be redirecting your traffic through their device. Disconnect, or use only your VPN / phone hotspot.' -f $st.Gateway, $b.GatewayMac, $st.GatewayMac)
            }
            # follow the change, so the comparison is always against what was last seen
            $b.GatewayMac = [string]$st.GatewayMac
            $b.SharedMacIps = @($st.SharedMacIps)
            if ($link.Bssid) { $b.Bssid = [string]$link.Bssid }
        } elseif ($st.GatewayMac -and (-not $b.GatewayMac)) {
            $b.GatewayMac = [string]$st.GatewayMac
            $b.SharedMacIps = @($st.SharedMacIps)
        }

        # 2. Normal roaming between access points
        if ($apMoved -and ($st.GatewayMac -eq $b.GatewayMac)) {
            Write-Log ('Moved to another access point of the same network ({0}); same router, so this looks like normal roaming.' -f $link.Bssid)
            $b.Bssid = [string]$link.Bssid
        } elseif ($link.Bssid -and (-not $b.Bssid)) {
            $b.Bssid = [string]$link.Bssid
        }

        # 3. Another device claiming the router hardware address
        if ($st.GatewayMac -and ($st.GatewayMac -eq $b.GatewayMac)) {
            $newShared = @(@($st.SharedMacIps) | Where-Object { @($b.SharedMacIps) -notcontains $_ })
            if ($newShared.Count -gt 0) {
                if (-not $settling) {
                    $sev = 'WARN'
                    if (@($b.SharedMacIps).Count -gt 0) { $sev = 'NOTE' }
                    Add-Alert 'arp' $sev 'Duplicate hardware address' ('Address(es) {0} now claim the same hardware address as the router {1}. This can be normal on some hotspots, and it is also how ARP spoofing shows up.' -f ($newShared -join ', '), $st.Gateway)
                }
                $b.SharedMacIps = @($b.SharedMacIps) + $newShared
            }
        }

        # 4. DNS servers
        if ($st.Dns -and ($st.Dns -ne $b.Dns)) {
            if ((-not $settling) -and $b.Dns -and (-not (Test-AlertSeverity 'dns' 'CRIT'))) {
                Add-Alert 'dns' 'WARN' 'DNS servers changed' ('The DNS servers changed from [{0}] to [{1}] while you stayed on the same network. A rogue DHCP or IPv6 device can do this to send you to fake sites.' -f $b.Dns, $st.Dns)
            }
            $b.Dns = [string]$st.Dns
        }

        # 5. Routes pushed by the network
        $newRoutes = @(@($st.Routes) | Where-Object { @($b.Routes) -notcontains $_ })
        if ($newRoutes.Count -gt 0) {
            $broad = @($newRoutes | Where-Object { $_ -notmatch '/32 via' })
            if ((-not $settling) -and $broad.Count -gt 0) {
                Add-Alert 'routes' 'WARN' 'New routes pushed' ('The network added routes to your laptop: {0}. This can pull traffic out of a VPN tunnel.' -f ($broad -join '; '))
            }
            $b.Routes = @($b.Routes) + $newRoutes
        }

        # 6. Proxy
        $pxNow = [string](Get-ProxyState).Text
        if ($pxNow -ne $b.Proxy) {
            if ($pxNow -ne 'none') {
                Add-Alert 'proxy' 'WARN' 'Proxy settings changed' ('A proxy appeared in your Windows settings: {0}. Remove it in Settings > Network > Proxy unless you set it yourself.' -f $pxNow)
            } else {
                Clear-Alert 'proxy'
            }
            $b.Proxy = $pxNow
        }

        # 7. Every 15 s: networks in range (cloned hotspots, attack tools, fake-name floods)
        if ($isWifi -and (($t % 3) -eq 0)) {
            $ctxLite = @{ Link = $link }
            Update-WifiFeed -Ctx $ctxLite
            Update-WifiDetectors
            $nowOuis = @(Get-TwinOuis)
            $freshOuis = @($nowOuis | Where-Object { @($b.TwinOuis) -notcontains $_ })
            if ($freshOuis.Count -gt 0) {
                if ((-not $settling) -and (@($b.TwinOuis).Count -gt 0) -and $script:Feed.WifiFind) {
                    $newMacs = @(@($script:Feed.WifiFind.SameMacs) | Where-Object { $_ -and ($freshOuis -contains ([string]$_).Substring(0, 8)) } | Select-Object -First 3)
                    Add-Alert 'twin' 'NOTE' 'New hardware is using your network name' ("Since you connected, '{0}' has also started coming from different hardware: {1}. A cloned hotspot appears exactly like this; so does a second router or extender being switched on. If you get disconnected, check before rejoining." -f [string]$link.Ssid, ($newMacs -join ', '))
                }
                $b.TwinOuis = @($b.TwinOuis) + $freshOuis
            }
            $f = $script:Feed.WifiFind
            if ($f) {
                if (@($f.Tools).Count -gt 0) {
                    Add-Alert 'rogueap' 'NOTE' 'Attack-tool network in range' ('A network named like a Wi-Fi attack tool is broadcasting nearby: {0}. Do not join it.' -f (@($f.Tools | Select-Object -First 3) -join ', '))
                } elseif ([int]$script:Mon.FreshSsids -ge 20) {
                    Add-Alert 'rogueap' 'NOTE' 'Burst of new network names' ('{0} never-seen network names appeared at once. A beacon-spam tool does that.' -f $script:Mon.FreshSsids)
                } else {
                    Clear-Alert 'rogueap'
                }
            }
        }

        # 8. Every 30 s: is the shield intact, did the DHCP server change, is encrypted DNS working
        if (($t % 6) -eq 4) {
            $state = Get-State
            $lite = @{ IfIndex = $ifIndex; Profile = $null }
            try { $lite.Profile = Get-NetConnectionProfile -InterfaceIndex $ifIndex -ErrorAction Stop | Select-Object -First 1 } catch { Add-Err 'Monitor.profile' $_ }
            if ($state.ShieldOn) {
                $ci = Get-CoreInfo -Ctx $lite
                $gi = Get-GuardInfo
                $miss = @($ci.Missing) + @($gi.Missing)
                if ((Test-Armed) -and ($miss.Count -gt 0)) {
                    Add-Alert 'integrity' 'WARN' 'Shield weakened' ('Something switched a protection off: {0}. Press ENGAGE SHIELD to put it back.' -f ($miss -join ', '))
                } elseif ($miss.Count -eq 0) {
                    Clear-Alert 'integrity'
                }
            }
            $dh = Get-DhcpInfo ([string]$ad.InterfaceGuid)
            if ($dh.Server -and $b.Dhcp -and ($dh.Server -ne $b.Dhcp)) {
                Add-Alert 'dhcp' 'WARN' 'DHCP server changed' ('Your network settings are now coming from {0} instead of {1}. A rogue DHCP server does exactly this.' -f $dh.Server, $b.Dhcp)
                $b.Dhcp = [string]$dh.Server
            } elseif ($dh.Server -and (-not $b.Dhcp)) {
                $b.Dhcp = [string]$dh.Server
            }
            $script:Feed.Dhcp = $dh
            if ($state.Dns -and $state.Dns.Active) {
                $conn = ''
                if ($lite.Profile) { $conn = [string]$lite.Profile.IPv4Connectivity }
                if ($conn -and ($conn -ne 'Internet')) { $script:Mon.DnsFail = [int]$script:Mon.DnsFail + 1 } else { $script:Mon.DnsFail = 0; Clear-Alert 'dnsfail' }
                if ([int]$script:Mon.DnsFail -ge 2) {
                    Add-Alert 'dnsfail' 'WARN' 'No internet with encrypted DNS' 'Windows reports no internet. If the Wi-Fi wants you to sign in again, press SECURE DNS to pause it, sign in, then switch it back on.'
                }
            }
        }

        # 9. Every minute: forged DNS answers, open ports
        if (($t % 12) -eq 7) {
            if (Test-InternetOpen $ifIndex) {
                $c = Test-DnsCanary
                $script:Feed.Canary = $c
                if ($c.State -eq 'forged') {
                    Add-Alert 'dns' 'CRIT' 'DNS answers forged' ('Lookups for well-known names came back with the wrong addresses ({0}). This network is redirecting you. Do not log in to anything.' -f $c.Detail)
                } elseif (($c.State -eq 'clean') -and (Test-AlertSeverity 'dns' 'CRIT')) {
                    Clear-Alert 'dns'
                }
                Update-CanaryDetectors
            }
            $script:Feed.Ports = @(Get-ListeningPorts)
        }

        # 10. Every three minutes: is HTTPS being stripped
        if (($t % 36) -eq 23) {
            if (Test-InternetOpen $ifIndex) {
                $u = Test-HttpsUpgrade
                $script:Feed.Upgrade = $u
                if ($u.State -eq 'stripped') {
                    Add-Alert 'strip' 'CRIT' 'HTTPS is being stripped' ('Sites that always switch to HTTPS are arriving over plain HTTP ({0}). Anything you type here can be read. Disconnect.' -f $u.Detail)
                } elseif ($u.State -eq 'clean') {
                    Clear-Alert 'strip'
                }
                Update-CanaryDetectors
            }
        }

        # 11. Port scans seen by the live traffic listener
        Update-TrafficDetector

        Update-Panels
    } catch {
        Add-Err 'Invoke-MonitorTick' $_
        Write-Log ('Monitor error: ' + $_.Exception.Message) 'ERROR'
    } finally {
        $script:Mon.Busy = $false
    }
}
