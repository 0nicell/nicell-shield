# Nicell Shield - self-test (read-only). Exercises every check, the real ON / OFF code with -WhatIf,
# the Bluetooth scanner and the dashboard, then writes selftest-report.txt and dashboard-preview.png.

function Add-Rep {
    param([string]$Line)
    [void]$script:Report.Add($Line)
}

# Where the report and pictures go: next to the app for a portable copy, the user's own
# app-data folder for an installed copy (Program Files is not writable without admin rights).
function Get-StOutDir {
    if ($script:StOutDir) { return $script:StOutDir }
    $d = [string]$script:AppDir
    $ok = $false
    if (-not $script:Installed) {
        try {
            $probe = Join-Path $d ('write-test-' + [System.Guid]::NewGuid().ToString('N') + '.tmp')
            [System.IO.File]::WriteAllText($probe, 'x')
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
            $ok = $true
        } catch { $ok = $false }
    }
    if (-not $ok) {
        $d = Join-Path $env:LOCALAPPDATA 'Nicell Shield'
        try { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force -ErrorAction Stop | Out-Null } } catch { $d = [string]$env:TEMP }
    }
    $script:StOutDir = $d
    return $d
}

# Builds a minimal IPv4 packet (TCP = 6, UDP = 17) for the traffic-listener test.
function New-TestPacket {
    param([string]$Src, [string]$Dst, [int]$Proto, [int]$Sport, [int]$Dport, [int]$Flags, [int]$Size = 60)
    if ($Size -lt 40) { $Size = 40 }
    $b = New-Object byte[] $Size
    $b[0] = 0x45
    $b[2] = [byte](($Size -shr 8) -band 255)
    $b[3] = [byte]($Size -band 255)
    $b[8] = 64
    $b[9] = [byte]$Proto
    $sa = ([System.Net.IPAddress]::Parse($Src)).GetAddressBytes()
    $da = ([System.Net.IPAddress]::Parse($Dst)).GetAddressBytes()
    for ($i = 0; $i -lt 4; $i++) { $b[12 + $i] = $sa[$i]; $b[16 + $i] = $da[$i] }
    $b[20] = [byte](($Sport -shr 8) -band 255)
    $b[21] = [byte]($Sport -band 255)
    $b[22] = [byte](($Dport -shr 8) -band 255)
    $b[23] = [byte]($Dport -band 255)
    if ($Proto -eq 6) { $b[33] = [byte]$Flags }
    return ,$b
}

function Test-Step {
    param([string]$Name, [scriptblock]$Body)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $o = & $Body
        $sw.Stop()
        Add-Rep ('PASS  {0,-24} {1,6} ms  {2}' -f $Name, $sw.ElapsedMilliseconds, (@($o) -join ' '))
    } catch {
        $sw.Stop()
        $script:StFail = [int]$script:StFail + 1
        $where = ''
        try { $where = (Split-Path -Leaf ([string]$_.InvocationInfo.ScriptName)) + ':' + [string]$_.InvocationInfo.ScriptLineNumber } catch { }
        Add-Rep ('FAIL  {0,-24} {1,6} ms  {2}  [{3}]' -f $Name, $sw.ElapsedMilliseconds, $_.Exception.Message, $where)
    }
}

function Invoke-SelfTest {
    $script:Report = New-Object System.Collections.ArrayList
    $script:StFail = 0
    $Error.Clear()
    Initialize-Log
    Add-Rep ('Nicell Shield {0} self-test - {1}' -f $script:AppVersion, (Get-Date).ToString('s'))
    # who started this run, and with which rights: the first thing to know when a launch misbehaves
    $stParent = '(gone)'
    try {
        $stMe = Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId={0}' -f $PID) -ErrorAction Stop
        $stPp = Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId={0}' -f [int]$stMe.ParentProcessId) -ErrorAction Stop
        if ($stPp -and $stPp.Name) { $stParent = [string]$stPp.Name }
    } catch { $stParent = '(unknown)' }
    $stLevel = 'unknown'
    try {
        $stGroups = @([System.Security.Principal.WindowsIdentity]::GetCurrent().Groups | ForEach-Object { [string]$_.Value })
        if ($stGroups -contains 'S-1-16-16384') { $stLevel = 'system' }
        elseif ($stGroups -contains 'S-1-16-12288') { $stLevel = 'high' }
        elseif ($stGroups -contains 'S-1-16-8192') { $stLevel = 'medium' }
        elseif ($stGroups -contains 'S-1-16-4096') { $stLevel = 'low' }
        else {
            $stWho = (& (Join-Path $script:SysDir 'whoami.exe') /groups /fo csv /nh 2>$null) -join ' '
            if ($stWho -match 'S-1-16-(\d+)') { $stLevel = switch ($Matches[1]) { '16384' { 'system' } '12288' { 'high' } '8192' { 'medium' } '4096' { 'low' } default { 'label ' + $Matches[1] } } }
        }
    } catch { }
    Add-Rep ('PowerShell {0} | 64-bit process: {1} | administrator: {2} | integrity: {3} | started by: {4}' -f $PSVersionTable.PSVersion, [System.Environment]::Is64BitProcess, (Test-IsAdmin), $stLevel, $stParent)
    Add-Rep ('App folder: {0} | installed copy: {1} | icon file: {2} | output folder: {3}' -f $script:AppDir, $script:Installed, [bool](Test-Path -LiteralPath $script:IconFile), (Get-StOutDir))
    $stHas = [bool](Test-Path -LiteralPath $script:StateFile)
    $stTrust = $false
    if ($stHas) { $stTrust = [bool](Test-TrustedOwner $script:StateFile) }
    Add-Rep ('Settings backup: present={0} admin-owned={1}' -f $stHas, $stTrust)
    try { Add-Rep ('Windows: {0} (build {1})' -f (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).Caption, [System.Environment]::OSVersion.Version.Build) } catch { Add-Rep 'Windows: (could not read)' }
    Add-Rep ''

    Test-Step 'Get-Context' {
        $script:StCtx = Get-Context
        $c = $script:StCtx
        $cat = ''
        if ($c.Profile) { $cat = [string]$c.Profile.NetworkCategory }
        ('adapter="{0}" wifi={1} ssid="{2}" bssid={3} signal={4} channel={5} band="{6}" radio="{7}" rx={8} tx={9} category={10}' -f $c.IfAlias, $c.IsWifi, $c.Link.Ssid, $c.Link.Bssid, $c.Link.Signal, $c.Link.Channel, $c.Link.Band, $c.Link.Radio, $c.Link.Rx, $c.Link.Tx, $cat)
    }
    Test-Step 'Get-NetState' {
        if ($script:StCtx.IfIndex) {
            $s = Get-NetState -IfIndex $script:StCtx.IfIndex
            ('gateway={0} mac={1} dns=[{2}] routes={3} neighbors={4}' -f $s.Gateway, $s.GatewayMac, $s.Dns, @($s.Routes).Count, @($s.Neighbors).Count)
        } else { 'not connected' }
    }
    Test-Step 'Get-CoreInfo' {
        $i = Get-CoreInfo -Ctx $script:StCtx
        ('coreOn={0}/5 missing=[{1}]' -f $i.CoreOn, ($i.Missing -join '; '))
    }
    Test-Step 'Get-GuardInfo' {
        $g = Get-GuardInfo
        $b = @(@($g.Browsers) | ForEach-Object { '{0}={1}({2})' -f $_.Name, $_.On, $_.Value }) -join ' '
        ('clearAuth={0} silentLogonOff={1} httpsOk={2} [{3}] webdav={4} swiftPairOff={5} missing=[{6}]' -f $g.ClearAuth, $g.SilentLogonOff, $g.HttpsOk, $b, $g.WebDav, $g.SwiftPairOff, ($g.Missing -join '; '))
    }
    Test-Step 'Wi-Fi nearby' {
        $nets = @(Get-WifiNearby)
        $f = Get-WifiFindings -Nets $nets -Ctx $script:StCtx
        $rows = @(Get-WifiRadarRows -Nets $nets -Ctx $script:StCtx)
        $top = @($rows | Select-Object -First 6 | ForEach-Object { '{0}:{1}%:ch{2}:{3}:{4}' -f $_.Name, $_.Signal, $_.Channel, $_.Sec, $_.Flag }) -join ' | '
        if ($script:StCtx.IsWifi -and ($nets.Count -eq 0)) { throw 'no networks were listed although this PC is on Wi-Fi (Location services are off, or this Windows language is not understood)' }
        ('networks={0} open={1} sameNameAps={2} clones=[{3}] secMismatch="{4}" tools=[{5}] :: {6}' -f $f.Total, $f.Open, $f.SameNameAps, (@($f.Clones) -join ','), $f.SecMismatch, (@($f.Tools) -join ','), $top)
    }
    Test-Step 'Wi-Fi scan parser (sample)' {
        # A recorded-format sample, so the parser and the evil-twin / attack-tool logic are checked even with no Wi-Fi adapter.
        $sample = @'

Interface name : Wi-Fi
There are 4 networks currently visible.

SSID 1 : CoffeeShop-Guest
    Network type            : Infrastructure
    Authentication          : Open
    Encryption              : None
    BSSID 1                 : 02:1a:2b:00:00:01
         Signal             : 82%
         Radio type         : 802.11ac
         Band               : 5 GHz
         Channel            : 36
         Bss Load:
             Connected Stations:         12
             Channel Utilization:        35 (13 %)
             Medium Available Capacity:  0 (0 us/s)
         Basic rates (Mbps) : 6 12 24
         Other rates (Mbps) : 9 18 36 48 54
    BSSID 2                 : 02:1a:2b:00:00:02
         Signal             : 60%
         Radio type         : 802.11n
         Band               : 2.4 GHz
         Channel            : 1
         Basic rates (Mbps) : 1 2 5.5 11
         Other rates (Mbps) : 6 9 12 18 24 36 48 54
    BSSID 3                 : 06:99:99:00:00:09
         Signal             : 71%
         Radio type         : 802.11n
         Band               : 2.4 GHz
         Channel            : 6
         Basic rates (Mbps) : 1 2 5.5 11
         Other rates (Mbps) : 6 9 12 18 24 36 48 54

SSID 2 : Home-Fibre
    Network type            : Infrastructure
    Authentication          : WPA2-Personal
    Encryption              : CCMP
    BSSID 1                 : 10:20:30:40:50:60
         Signal             : 44%
         Radio type         : 802.11ax
         Band               : 5 GHz
         Channel            : 100
         Hash-to-Element:   : Supported
         Basic rates (Mbps) : 6 12 24
         Other rates (Mbps) : 9 18 36 48 54

SSID 3 : Pineapple_A1B2
    Network type            : Infrastructure
    Authentication          : Open
    Encryption              : None
    BSSID 1                 : 00:13:37:a1:b2:c3
         Signal             : 38%
         Radio type         : 802.11n
         Band               : 2.4 GHz
         Channel            : 11
         Basic rates (Mbps) : 1 2 5.5 11
         Other rates (Mbps) : 6 9 12 18 24 36 48 54

SSID 4 : 
    Network type            : Infrastructure
    Authentication          : WPA3-Personal
    Encryption              : CCMP
    BSSID 1                 : 66:77:88:99:aa:bb
         Signal             : 15%
         Radio type         : 802.11ax
         Band               : 6 GHz
         Channel            : 37
         Basic rates (Mbps) : 6 12 24
         Other rates (Mbps) : 9 18 36 48 54

'@
        $nets = @(ConvertFrom-WlanScan $sample)
        $ctx2 = @{ Link = @{ Ssid = 'CoffeeShop-Guest'; Bssid = '02:1A:2B:00:00:01' } }
        $f = Get-WifiFindings -Nets $nets -Ctx $ctx2
        $rows = @(Get-WifiRadarRows -Nets $nets -Ctx $ctx2)
        $b0 = @()
        if ($nets.Count -gt 0) { $b0 = @($nets[0].Bss) }
        $got = ('nets={0} bss={1} sig={2} ch={3} auth={4} total={5} open={6} same={7} clones={8} tools={9} rows={10} first={11}:{12}:ch{13}:{14} last={15}' -f $nets.Count, $b0.Count, (@($b0 | ForEach-Object { $_.Signal }) -join ','), (@($b0 | ForEach-Object { $_.Channel }) -join ','), [string]$nets[0].Auth, $f.Total, $f.Open, $f.SameNameAps, (@($f.Clones) -join ';'), (@($f.Tools) -join ';'), $rows.Count, $rows[0].Name, $rows[0].Signal, $rows[0].Channel, $rows[0].Flag, $rows[$rows.Count - 1].Name)
        $want = 'nets=4 bss=3 sig=82,60,71 ch=36,1,6 auth=Open total=4 open=2 same=3 clones=06:99:99:00:00:09 at 71% tools=Pineapple_A1B2 rows=4 first=CoffeeShop-Guest:82:ch36:YOU last=(hidden network)'
        if ($got -ne $want) { throw ('parser result differs from the expected one. got: ' + $got) }
        ('as expected: ' + $got)
    }
    Test-Step 'Traffic listener (sample)' {
        # Hand-made packets through the real classifier: works without administrator rights and without a network.
        if (-not (Initialize-TrafficSniffer)) { throw ('the listener did not build: ' + [string]$script:Traffic.Note) }
        $s = New-Object NicellNet.Sniffer
        $me = '192.0.2.10'
        $s.Initialize($me, 24)
        foreach ($port in @(21, 22, 23, 445, 3389, 5900, 8080)) { $p = New-TestPacket '192.0.2.77' $me 6 40000 $port 2 60; $s.Feed($p, $p.Length) }
        $p = New-TestPacket '192.0.2.77' $me 6 40000 445 16 200; $s.Feed($p, $p.Length)
        $p = New-TestPacket '192.0.2.50' '224.0.0.251' 17 5353 5353 0 120; $s.Feed($p, $p.Length)
        $p = New-TestPacket $me '198.51.100.7' 6 50000 443 24 1000; $s.Feed($p, $p.Length)
        $p = New-TestPacket '198.51.100.7' $me 6 443 50000 24 1400; $s.Feed($p, $p.Length)
        $p = New-TestPacket '192.0.2.77' '192.0.2.88' 6 1 2 2 60; $s.Feed($p, $p.Length)
        $rows = @($s.Snapshot())
        $scan = @($rows | Where-Object { [string]$_.Ip -eq '192.0.2.77' })[0]
        $cast = @($rows | Where-Object { [string]$_.Ip -eq '192.0.2.50' })[0]
        $inet = @($rows | Where-Object { $_.Internet })[0]
        $got = ('rows={0} ports={1} syn={2} in={3} cast={4}:{5} inetOut={6} inetIn={7} hosts={8} ignored={9}' -f $rows.Count, (@($scan.PortsIn) -join ','), $scan.SynIn, $scan.BytesIn, $cast.PacketsCast, (@($cast.CastPorts) -join ','), $inet.BytesOut, $inet.BytesIn, $inet.Hosts, $s.Ignored)
        $want = 'rows=3 ports=21,22,23,445,3389,5900,8080 syn=7 in=620 cast=1:5353 inetOut=1000 inetIn=1400 hosts=1 ignored=1'
        if ($got -ne $want) { throw ('the classifier result differs from the expected one. got: ' + $got) }
        # and through the app's own bookkeeping: the knocking device must come out flagged
        $keepLocal = $script:Traffic.Local
        Reset-TrafficState
        $script:Traffic.Local = $me
        Add-TrafficInterval -Rows $rows -Seconds 2
        $sc = @(Get-TrafficScanners)
        $view = @(Get-TrafficRows)
        $flag = @($view | Where-Object { [string]$_.Tag -eq 'PROBING' })
        $said = ''
        if ($flag.Count -gt 0) { $said = [string]$flag[0].Doing }
        Reset-TrafficState
        $script:Traffic.Local = $keepLocal
        if (($sc.Count -ne 1) -or ([string]$sc[0].Ip -ne '192.0.2.77') -or ($flag.Count -ne 1)) { throw ('the port-scan logic did not flag the test device (scanners={0}, flagged rows={1})' -f $sc.Count, $flag.Count) }
        ('as expected: ' + $got + ' | flagged: ' + $said)
    }
    Test-Step 'Traffic monitor (live)' {
        Start-TrafficWatch -Ctx $script:StCtx
        Update-TrafficSpeed
        Start-Sleep -Milliseconds 1300
        Update-TrafficSpeed
        $out = ('speed down={0} up={1} | listener mode={2} note="{3}"' -f (Format-Rate ([double]$script:Traffic.Down)), (Format-Rate ([double]$script:Traffic.Up)), $script:Traffic.Mode, $script:Traffic.Note)
        if (-not $script:Traffic.Nic) { throw 'the network adapter counters were not found' }
        if ($script:Traffic.Mode -eq 'live') {
            Start-Sleep -Seconds 4
            Update-TrafficPeers
            $sn = $script:Traffic.Sniffer
            $view = @(Get-TrafficRows)
            $top = @($view | Select-Object -First 6 | ForEach-Object { '{0} [{1}] {2} ({3})' -f $_.Ip, $_.Tag, $_.Doing, (Format-Rate ([double]$_.Rate)) }) -join ' | '
            $out += (' | capture={0} packets={1} ignored={2} devices={3} internet in={4} out={5} servers={6} :: {7}' -f $sn.Mode, $sn.Total, $sn.Ignored, $script:Traffic.Peers.Count, (Format-Rate ([double]$script:Traffic.Inet.In)), (Format-Rate ([double]$script:Traffic.Inet.Out)), $script:Traffic.Inet.Hosts, $top)
            if ([int64]$sn.Total -eq 0) { throw ('the listener started but saw no packets in 4 seconds. ' + $out) }
        } elseif (Test-IsAdmin) {
            throw ('running as administrator but the listener did not start. ' + $out)
        }
        $out
    }
    Test-Step 'DHCP / DNS / HTTPS' {
        $d = Get-DhcpInfo ([string]$script:StCtx.IfGuid)
        $c = Test-DnsCanary
        $u = Test-HttpsUpgrade
        ('dhcpServer={0} ip={1} domain="{2}" | dnsCanary={3} {4} | httpsUpgrade={5} {6}' -f $d.Server, $d.Ip, $d.Domain, $c.State, $c.Detail, $u.State, $u.Detail)
    }
    Test-Step 'Keyboards / ports' {
        $k = @(Get-Keyboards)
        $p = @(Get-ListeningPorts)
        $ks = @($k | ForEach-Object { '{0}/{1}/{2}' -f $_.Bus, $_.VidPid, $_.Suspicious }) -join ' '
        $ps = @($p | Select-Object -First 12 | ForEach-Object { '{0}:{1}' -f $_.Port, $_.Proc }) -join ' '
        ('keyboards={0} [{1}] | ports={2} [{3}]' -f $k.Count, $ks, $p.Count, $ps)
    }
    Test-Step 'Bluetooth radio + paired' {
        $script:StRadio = Get-BtRadioState
        $p = @(Get-BtPaired)
        ('radio={0} paired={1} [{2}]' -f $script:StRadio, $p.Count, (@($p | Select-Object -First 6 | ForEach-Object { '{0}({1})' -f $_.Name, $_.Kind }) -join ', '))
    }
    Test-Step 'Bluetooth scanner (6 s)' {
        if ($script:StRadio -ne 'On') { return ('skipped: radio is ' + [string]$script:StRadio) }
        Start-BleWatch
        if ($script:Ble.Mode -ne 'events') { throw ('the scanner did not start: ' + [string]$script:Ble.Note) }
        Start-Sleep -Seconds 6
        $st = Read-BleEvents
        $rows = @(Get-BleRadarRows @())
        $top = @($rows | Select-Object -First 8 | ForEach-Object { '{0}:{1}dBm:{2}:{3}' -f $_.Name, $_.Rssi, $_.Type, $_.Flag }) -join ' | '
        $kinds = @{}
        foreach ($d in @($script:Ble.Devices.Values)) { foreach ($k in @($d.Kinds.Keys)) { $kinds[$k] = [int]$kinds[$k] + 1 } }
        $ks = @($kinds.Keys | ForEach-Object { '{0}={1}' -f $_, $kinds[$_] }) -join ' '
        $ls = ''
        try { $ls = ('status={0} heard={1} dropped={2} stop={3}' -f $script:Ble.Listener.Status, $script:Ble.Listener.Total, $script:Ble.Listener.Dropped, $script:Ble.Listener.StopReason) } catch { $ls = 'status unavailable' }
        ('mode={0} build={1} {2} | events={3} devices={4} newPair={5} kinds[{6}] :: {7}' -f $script:Ble.Mode, $script:Ble.Build, $ls, $st.Events, $script:Ble.Devices.Count, $st.NewPair, $ks, $top)
    }
    Test-Step 'Apply+restore (WhatIf)' {
        $script:Dry = $true
        $script:DryJson = $null
        $parts = @()
        try {
            foreach ($x in (@(Enable-Shield) + @(Enable-Guards))) { $parts += ('ON {0}: ok={1} ({2})' -f $x.Step, $x.Ok, $x.Msg) }
            $mid = Get-State
            $parts += ('saved state: shieldOn={0} firewallProfiles={1} wpad={2} guard={3} policies={4}' -f $mid.ShieldOn, @($mid.Firewall.Keys).Count, [bool]$mid.Wpad, [bool]$mid.Guard, @($mid.Guard.Policies).Count)
            foreach ($x in (@(Disable-Guards) + @(Disable-Shield))) { $parts += ('OFF {0}: ok={1} ({2})' -f $x.Step, $x.Ok, $x.Msg) }
            $end = Get-State
            $parts += ('end state: shieldOn={0} guard={1}' -f $end.ShieldOn, [bool]$end.Guard)
            try {
                Set-Service -Name 'Spooler' -StartupType Manual -ErrorAction Stop -WhatIf
                $parts += 'accepts Set-Service: yes'
            } catch { $parts += ('accepts Set-Service: NO - ' + $_.Exception.Message) }
        } finally {
            $script:Dry = $false
            $script:DryJson = $null
        }
        ("`r`n        " + ($parts -join "`r`n        "))
    }
    Test-Step 'Full scan + dashboard' {
        Initialize-Ui
        Register-UiEvents
        Update-View
        $mods = @($script:Modules | ForEach-Object { '{0}={1}' -f $_.Key, $_.State }) -join ' '
        $dets = @(Get-DetView | ForEach-Object { '{0}={1}' -f $_.Key, $_.State }) -join ' '
        ("scale={0} form={1}x{2} status='{3}' score={4}`r`n        modules: {5}`r`n        detectors: {6}" -f $script:Scale, $script:Ui.Form.Width, $script:Ui.Form.Height, $script:Status.Title, $script:Status.Score, $mods, $dets)
    }
    Test-Step 'Launcher support' {
        $others = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop | Where-Object { ([int]$_.ProcessId -ne $PID) -and ([string]$_.CommandLine -match '(?i)NicellShield\.ps1|WiFiShield\.ps1') }).Count
        $ico = 'missing'
        if (Test-Path -LiteralPath $script:IconFile) {
            $i = New-Object System.Drawing.Icon([string]$script:IconFile)
            $ico = ('{0}x{1}' -f $i.Width, $i.Height)
            $i.Dispose()
        }
        $me = ''
        try { $me = [string](Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId={0}' -f $PID) -ErrorAction Stop).CommandLine } catch { }
        $win = 'console window'
        try {
            Add-Type -Namespace NicellNative -Name Con -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();' -ErrorAction Stop
            if ([NicellNative.Con]::GetConsoleWindow() -eq [IntPtr]::Zero) { $win = 'no console window' }
        } catch { $win = 'console check unavailable' }
        ('icon={0} otherCopiesRunning={1} restoreFn={2} stopFn={3} | {4} | started as: {5}' -f $ico, $others, [bool](Test-Cmd 'Invoke-Restore'), [bool](Test-Cmd 'Stop-OtherInstances'), $win, $me)
    }
    Test-Step 'Monitor (4 checks)' {
        $errBefore = $script:Errors.Count
        for ($n = 0; $n -lt 4; $n++) {
            Invoke-MonitorTick
            Invoke-TrafficTick
            Start-Sleep -Milliseconds 400
        }
        $tickErrs = @($script:Errors | Select-Object -Skip $errBefore | Where-Object { [string]$_ -match '^(Invoke-MonitorTick|Invoke-TrafficTick|Update-Traffic)' })
        if ($tickErrs.Count -gt 0) { throw ('the monitor loop reported errors: ' + ($tickErrs -join ' || ')) }
        ('ticks={0} alerts={1} [{2}] bleDevices={3} wifiRows={4} lan={5}' -f $script:Mon.Tick, $script:Mon.Alerts.Count, (@($script:Mon.Alerts.Keys) -join ','), $script:Ble.Devices.Count, @($script:Feed.WifiRows).Count, @($script:Feed.Lan).Count)
    }
    Test-Step 'Dashboard picture' {
        Add-FeedLine 'OK' 'Self-test: this is how lines in the live feed look.'
        Add-FeedLine 'WATCH' 'Self-test: a watch-level line.'
        Add-FeedLine 'ALERT' 'Self-test: an alert-level line.'
        $png = Join-Path (Get-StOutDir) 'dashboard-preview.png'
        Save-UiPreview $png
        ('saved {0}' -f $png)
    }
    Test-Step 'Dashboard picture (demo data)' {
        # Made-up radar rows and one alert, so every painter is exercised even on a PC with no Wi-Fi or Bluetooth.
        # Nothing here is saved or acted on: it only feeds the second picture.
        $script:Feed.WifiRows = @(
            @{ Name = 'CoffeeShop-Guest'; Signal = 82; Channel = 36; Sec = 'Open'; Aps = 3; Flag = 'YOU'; Open = $true },
            @{ Name = 'Home-Fibre-5G'; Signal = 64; Channel = 44; Sec = 'WPA2-Personal'; Aps = 1; Flag = ''; Open = $false },
            @{ Name = 'Free Public WiFi'; Signal = 55; Channel = 6; Sec = 'Open'; Aps = 1; Flag = 'OPEN'; Open = $true },
            @{ Name = 'Pineapple_A1B2'; Signal = 47; Channel = 11; Sec = 'Open'; Aps = 1; Flag = 'TOOL'; Open = $true },
            @{ Name = 'A-very-long-network-name-that-must-not-overflow'; Signal = 31; Channel = 1; Sec = 'WPA3-Personal'; Aps = 2; Flag = ''; Open = $false },
            @{ Name = '(hidden network)'; Signal = 12; Channel = 149; Sec = 'WPA2-Enterprise'; Aps = 1; Flag = ''; Open = $false }
        )
        $script:Feed.WifiFind = @{ Total = 6; Open = 3; Clones = @(); Tools = @('Pineapple_A1B2'); SameNameAps = 3; SecMismatch = '' }
        $script:Feed.Link = @{ Ssid = 'CoffeeShop-Guest'; Bssid = '02:1A:2B:00:00:01'; Signal = 82; Channel = 36; Radio = '802.11ac'; Band = '5 GHz'; Rx = 173; Tx = 173; Ok = $true; Error = '' }
        if ($script:Last -and $script:Last.Ctx) { $script:Last.Ctx.IsWifi = $true; $script:Last.Ctx.NetName = 'CoffeeShop-Guest' }
        $script:Feed.BtRadio = 'On'
        $script:Ble.Mode = 'events'
        $script:Feed.BtPaired = @(@{ Name = 'Headphones'; Addr = '020000000001' }, @{ Name = 'Wireless Mouse'; Addr = '020000000002' })
        $script:Feed.BtRows = @(
            @{ Name = 'Flipper Demo'; Rssi = -48; Type = 'Flipper Zero'; Flag = 'FLIPPER'; Rank = 3; Addr = '80E1260011AA' },
            @{ Name = 'Bluetooth Keyboard'; Rssi = -61; Type = 'keyboard'; Flag = 'KEYBD'; Rank = 2; Addr = 'F01122334455' },
            @{ Name = '(Swift Pair device)'; Rssi = -70; Type = 'Swift Pair'; Flag = 'PAIR?'; Rank = 1; Addr = 'C01122334455' },
            @{ Name = 'Earbuds'; Rssi = -57; Type = 'Apple pairing'; Flag = ''; Rank = 0; Addr = 'D01122334455' },
            @{ Name = '(unnamed)'; Rssi = -88; Type = ''; Flag = ''; Rank = 0; Addr = 'E01122334455' }
        )
        # the link panel, the traffic panel and the live feed must not show this PC's real network either
        if ($script:Last -and $script:Last.Audit -and $script:Last.Audit.Net) {
            $script:Last.Audit.Net.Gateway = '192.168.0.1'
            $script:Last.Audit.Net.GatewayMac = '02:1A:2B:00:00:FE'
            $script:Last.Audit.Net.Dns = '192.168.0.1'
        }
        $script:Feed.Dhcp = @{ Server = '192.168.0.1'; Domain = ''; Ip = '192.168.0.24' }
        $script:Feed.Lan = @()
        $script:Traffic.Demo = $true
        $script:Traffic.Mode = 'live'
        $script:Traffic.Note = ''
        $script:Traffic.Down = 4200000.0
        $script:Traffic.Up = 610000.0
        $script:Traffic.Hist.Clear()
        for ($hi = 0; $hi -lt 60; $hi++) {
            $dv = 2400000.0 + (1700000.0 * [Math]::Sin($hi / 6.0)) + (600000.0 * [Math]::Sin($hi / 1.7))
            $uv = 420000.0 + (260000.0 * [Math]::Sin(($hi / 4.0) + 1.0))
            if ($dv -lt 0) { $dv = 0 }
            if ($uv -lt 0) { $uv = 0 }
            [void]$script:Traffic.Hist.Add(@([double]$dv, [double]$uv))
        }
        # What a PC with the Shield on really shows: its own traffic and who else is on the network.
        $script:Traffic.Rows = @(
            @{ Ip = '192.168.0.1'; Tag = 'ROUTER'; Doing = 'your internet traffic, 14 servers'; Rate = 4810000.0; Level = 4; Kind = 'ok'; Rank = 5 },
            @{ Ip = '192.168.0.31'; Tag = ''; Doing = 'exchanging data with this PC'; Rate = 310000.0; Level = 3; Kind = 'ok'; Rank = 3 },
            @{ Ip = '192.168.0.23'; Tag = ''; Doing = 'quiet'; Rate = 0.0; Level = 0; Kind = 'quiet'; Rank = 0 },
            @{ Ip = '192.168.0.42'; Tag = ''; Doing = 'quiet'; Rate = 0.0; Level = 0; Kind = 'quiet'; Rank = 0 },
            @{ Ip = '192.168.0.58'; Tag = ''; Doing = 'quiet'; Rate = 0.0; Level = 0; Kind = 'quiet'; Rank = 0 },
            @{ Ip = '192.168.0.77'; Tag = ''; Doing = 'quiet'; Rate = 0.0; Level = 0; Kind = 'quiet'; Rank = 0 }
        )
        $script:Mon.Alerts = @{}
        try { $script:Ui.FeedBox.Clear() } catch { }
        Add-FeedLine 'OK' 'Shield engaged: firewall, password guard and Bluetooth guard are on.'
        Add-FeedLine 'WATCH' 'Bluetooth keyboard advertising: Bluetooth Keyboard is offering itself as a keyboard nearby.'
        Add-FeedLine 'ALERT' 'Flipper Zero nearby: Flipper Demo is in Bluetooth range (-48 dBm, very close).'
        $script:Mon.Alerts['flipper'] = @{ Sig = 'demo'; Severity = 'WARN'; Title = 'Flipper Zero nearby'; Text = 'Demo alert for the self-test picture.'; At = (Get-Date) }
        Add-FeedLine 'WATCH' 'DEMO DATA: every network, device and address in this picture is made up.'
        Update-Banner
        Update-Panels
        $png2 = Join-Path (Get-StOutDir) 'dashboard-demo.png'
        Save-UiPreview $png2
        $script:Mon.Alerts.Remove('flipper')
        $script:Traffic.Demo = $false
        ('saved {0} status=''{1}''' -f $png2, $script:Status.Title)
    }
    try {
        Stop-BleWatch
        Stop-TrafficWatch
        $script:FeedSink = $null
        if ($script:Ui.Tray) { $script:Ui.Tray.Visible = $false; $script:Ui.Tray.Dispose() }
        if ($script:Ui.Form) { $script:Ui.Form.Dispose() }
    } catch { }

    Add-Rep ''
    Add-Rep ('Handled notes ({0}):' -f $script:Errors.Count)
    foreach ($x in $script:Errors) { Add-Rep ('  ' + [string]$x) }
    Add-Rep ''
    $real = @()
    $denied = 0
    $stAdmin = [bool](Test-IsAdmin)
    for ($n = $Error.Count - 1; $n -ge 0; $n--) {
        $er = $Error[$n]
        $msg = ''
        try { $msg = [string]$er.Exception.Message } catch { $msg = [string]$er }
        if ($msg -match '^Property .* does not exist at path') { continue }
        if ($msg -match "^Cannot find path 'HK.*because it does not exist") { continue }
        if ($msg -match '^No MSFT_NetFirewallRule objects found') { continue }
        if ((-not $stAdmin) -and ($msg -match '^Access is denied')) { $denied++; continue }
        $ln = ''
        try { $ln = (Split-Path -Leaf ([string]$er.InvocationInfo.ScriptName)) + ':' + [string]$er.InvocationInfo.ScriptLineNumber } catch { }
        if ($msg.Length -gt 240) { $msg = $msg.Substring(0, 240) }
        $real += ('  {0}: {1}' -f $ln, $msg)
    }
    Add-Rep ('PowerShell error records, missing-registry-value noise removed ({0}):' -f $real.Count)
    foreach ($x in @($real | Select-Object -First 60)) { Add-Rep $x }
    if ($denied -gt 0) { Add-Rep ('  (plus {0} "Access is denied" from firewall queries: expected, the self-test runs without administrator rights; the app itself runs as administrator)' -f $denied) }
    Add-Rep ''
    if ($script:StFail -eq 0) { Add-Rep 'RESULT: all steps ran.' } else { Add-Rep ('RESULT: {0} step(s) FAILED.' -f $script:StFail) }

    $path = Join-Path (Get-StOutDir) 'selftest-report.txt'
    $text = ($script:Report -join "`r`n") + "`r`n"
    try { [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false))) } catch { $path = '(could not write the report file)' }
    Write-Output $text
    Write-Output ('Report saved to: ' + $path)
    if ($script:ShowReport -and (Test-Path -LiteralPath $path)) {
        try { Start-Process -FilePath $script:Notepad -ArgumentList ('"{0}"' -f $path) } catch { }
    }
}
