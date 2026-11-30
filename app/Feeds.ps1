# Nicell Shield - live feeds: nearby Wi-Fi, Bluetooth radar, keyboards, open ports, DNS / HTTPS checks.

$script:ToolSsidRx = '(?i)pineapple|marauder|pwnagotchi|flipper|deauth|hak5|nugget|evil.?twin|esp32|esp8266|\bkali\b|pwned|rick.?roll'
$script:ToolNameRx = '(?i)flipper|bad.?kb|bad.?usb|bad.?bt|marauder|pwnagotchi|m5stick|cardputer|hackrf|proxmark|o\.mg\b|rubber.?ducky|keystroke.?inject'
# USB vendor IDs of hobbyist microcontroller boards (Arduino, Raspberry Pi Pico, SparkFun, Adafruit, V-USB, Atmel, pid.codes, STMicro, WCH).
$script:HobbyVids = @('2341', '2A03', '2E8A', '1B4F', '239A', '16C0', '03EB', '1209', '0483', '1A86')
$script:BleMakers = @{ 76 = 'Apple'; 6 = 'Microsoft'; 117 = 'Samsung'; 224 = 'Google'; 135 = 'Garmin'; 158 = 'Bose'; 301 = 'Sony'; 741 = 'Espressif (ESP32)'; 89 = 'Nordic'; 911 = 'Xiaomi'; 369 = 'Amazon' }
$script:PortNames = @{ 21 = 'FTP'; 22 = 'SSH'; 23 = 'Telnet'; 80 = 'web server'; 135 = 'Windows RPC'; 139 = 'NetBIOS'; 443 = 'web server'; 445 = 'file sharing (SMB)'; 1433 = 'SQL Server'; 3000 = 'dev server'; 3306 = 'MySQL'; 3389 = 'Remote Desktop'; 5040 = 'Windows service'; 5173 = 'dev server'; 5357 = 'device discovery'; 5432 = 'PostgreSQL'; 5900 = 'VNC'; 7680 = 'Windows Update sharing'; 8000 = 'dev server'; 8080 = 'web server'; 27017 = 'MongoDB' }
$script:RiskyPorts = @(21, 22, 23, 80, 139, 445, 1433, 3000, 3306, 3389, 5173, 5432, 5900, 8000, 8080, 27017)

$script:WinRtReady = $null
$script:AsTaskGeneric = $null
$script:Ble = @{ Mode = 'off'; Note = ''; Watcher = $null; Listener = $null; Build = ''; FailNote = ''; Since = $null; Devices = @{}; Radio = 'Unknown'; NewLog = (New-Object System.Collections.ArrayList); Dropped = 0; Total = 0 }

# ----------------------------------------------------------------------------
# Nearby Wi-Fi
# ----------------------------------------------------------------------------
function Get-WifiNearby {
    $r = Invoke-Native -File $script:Netsh -Arguments 'wlan show networks mode=bssid' -TimeoutMs 5000
    if ($r.ExitCode -ne 0) { return @() }
    return @(ConvertFrom-WlanScan ([string]$r.StdOut))
}

# Turns the text of "netsh wlan show networks mode=bssid" into one entry per network name.
function ConvertFrom-WlanScan {
    param([string]$Text)
    $nets = New-Object System.Collections.ArrayList
    $cur = $null
    $bss = $null
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line -match '^SSID\s+\d+\s*:\s?(.*)$') {
            $cur = @{ Ssid = $Matches[1].Trim(); Auth = ''; Enc = ''; Bss = (New-Object System.Collections.ArrayList) }
            [void]$nets.Add($cur)
            $bss = $null
        } elseif ($cur -and ($line -match '^\s+BSSID\s+\d+\s*:\s*([0-9A-Fa-f]{2}(?:[:\-][0-9A-Fa-f]{2}){5})')) {
            $bss = @{ Mac = $Matches[1].ToUpper().Replace('-', ':'); Signal = 0; Channel = 0; Band = '' }
            [void]$cur.Bss.Add($bss)
        } elseif ($bss -and ($bss.Signal -eq 0) -and ($line -match ':\s*(\d{1,3})%\s*$')) {
            $bss.Signal = [int]$Matches[1]
        } elseif ($bss -and ($bss.Channel -eq 0) -and ($line -match '^\s*Channel\s*:\s*(\d+)\s*$')) {
            $bss.Channel = [int]$Matches[1]
        } elseif ($bss -and (-not $bss.Band) -and ($line -match '^\s*Band\s*:\s*(.+)$')) {
            $bss.Band = $Matches[1].Trim()
        } elseif ($cur -and (-not $bss) -and ($line -match '^\s*Authentication\s*:\s*(.+)$')) {
            $cur.Auth = $Matches[1].Trim()
        } elseif ($cur -and (-not $bss) -and ($line -match '^\s*Encryption\s*:\s*(.+)$')) {
            $cur.Enc = $Matches[1].Trim()
        }
    }
    return $nets.ToArray()
}

# What the list of nearby networks says about the one we are on.
function Get-WifiFindings {
    param($Nets, $Ctx)
    $f = @{ Total = 0; Open = 0; Clones = @(); Tools = @(); SameNameAps = 0; SameMacs = @(); SecMismatch = '' }
    $curSsid = [string]$Ctx.Link.Ssid
    $curBssid = [string]$Ctx.Link.Bssid
    $ownAuth = ''
    foreach ($n in @($Nets)) {
        if (-not $n) { continue }
        foreach ($b in @($n.Bss)) { if ($b -and ([string]$b.Mac -eq $curBssid)) { $ownAuth = [string]$n.Auth } }
    }
    foreach ($n in @($Nets)) {
        if (-not $n) { continue }
        $f.Total++
        if ([string]$n.Auth -match '^(?i)open') { $f.Open++ }
        if (([string]$n.Ssid) -and ([string]$n.Ssid -match $script:ToolSsidRx)) { $f.Tools += [string]$n.Ssid }
        if ($curSsid -and $curBssid -and ([string]$n.Ssid -eq $curSsid)) {
            if ($ownAuth -and ([string]$n.Auth) -and ([string]$n.Auth -ne $ownAuth)) { $f.SecMismatch = [string]$n.Auth }
            $fam = $curBssid.Substring(3, 5)
            foreach ($b in @($n.Bss)) {
                if (-not $b) { continue }
                $f.SameNameAps++
                $mac = [string]$b.Mac
                if ($mac) { $f.SameMacs += $mac }
                if (($mac -ne $curBssid) -and ($mac.Length -ge 8) -and ($mac.Substring(3, 5) -ne $fam)) { $f.Clones += ('{0} at {1}%' -f $mac, $b.Signal) }
            }
        }
    }
    return $f
}

# Rows for the radar panel: one per network name, strongest first.
function Get-WifiRadarRows {
    param($Nets, $Ctx)
    $rows = @()
    $curSsid = [string]$Ctx.Link.Ssid
    foreach ($n in @($Nets)) {
        if (-not $n) { continue }
        $best = 0
        $ch = 0
        foreach ($b in @($n.Bss)) { if ($b -and ([int]$b.Signal -gt $best)) { $best = [int]$b.Signal; $ch = [int]$b.Channel } }
        $name = [string]$n.Ssid
        if (-not $name) { $name = '(hidden network)' }
        $sec = [string]$n.Auth
        $open = [bool]($sec -match '^(?i)open')
        $flag = ''
        if ($curSsid -and ($name -eq $curSsid)) { $flag = 'YOU' }
        elseif ($name -match $script:ToolSsidRx) { $flag = 'TOOL' }
        elseif ($open) { $flag = 'OPEN' }
        $rows += @{ Name = $name; Signal = $best; Channel = $ch; Sec = $sec; Aps = @($n.Bss).Count; Flag = $flag; Open = $open }
    }
    return @($rows | Sort-Object { -1 * [int]$_.Signal })
}

# ----------------------------------------------------------------------------
# Bluetooth
# ----------------------------------------------------------------------------
function Initialize-WinRt {
    if ($null -ne $script:WinRtReady) { return $script:WinRtReady }
    try {
        Add-Type -AssemblyName System.Runtime.WindowsRuntime -ErrorAction Stop
        $script:AsTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
        $script:WinRtReady = [bool]$script:AsTaskGeneric
    } catch {
        Add-Err 'Initialize-WinRt' $_
        $script:WinRtReady = $false
    }
    return $script:WinRtReady
}

function Wait-WinRt {
    param($Op, [Type]$ResultType, [int]$Ms = 4000)
    $task = $script:AsTaskGeneric.MakeGenericMethod($ResultType).Invoke($null, @($Op))
    if (-not $task.Wait($Ms)) { throw 'the Windows Bluetooth service did not answer in time' }
    return $task.Result
}

# 'On' | 'Off' | 'Disabled' | 'Absent' | 'Unknown'
function Get-BtRadioState {
    try {
        if (-not (Initialize-WinRt)) { return 'Unknown' }
        [void][Windows.Devices.Radios.Radio, Windows.System.Devices, ContentType = WindowsRuntime]
        $radios = Wait-WinRt ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) ([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]]) 4000
        foreach ($r in $radios) {
            if ([string]$r.Kind -eq 'Bluetooth') { return [string]$r.State }
        }
        return 'Absent'
    } catch {
        Add-Err 'Get-BtRadioState' $_
        return 'Unknown'
    }
}

# Devices this PC is paired with (address + name).
function Get-BtPaired {
    $list = @()
    $script:BtPairedOk = $true
    try {
        $devs = @(Get-CimInstance -ClassName Win32_PnPEntity -Filter "PNPClass='Bluetooth'" -ErrorAction Stop)
        foreach ($d in $devs) {
            $id = [string]$d.PNPDeviceID
            if ($id -match '^BTH(ENUM|LE)\\DEV_([0-9A-Fa-f]{12})') {
                $kind = 'Classic'
                if ($Matches[1] -eq 'LE') { $kind = 'LE' }
                $list += @{ Name = [string]$d.Name; Addr = $Matches[2].ToUpper(); Kind = $kind; Id = $id }
            }
        }
    } catch { Add-Err 'Get-BtPaired' $_; $script:BtPairedOk = $false }
    return $list
}

# Windows PowerShell cannot subscribe to Windows Runtime events itself, so a small compiled listener
# receives the Bluetooth advertisements and queues them; the app drains the queue on every monitor tick.
$script:BleListenerSource = @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Threading;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Storage.Streams;

namespace NicellBle
{
    public sealed class Advert
    {
        public ulong Address;
        public int Rssi;
        public string Name;
        public string[] Uuids;
        public int[] Companies;
        public int[] FirstBytes;
        public int Appearance;
        public bool FastPair;
    }

    public sealed class Listener
    {
        private BluetoothLEAdvertisementWatcher watcher;
        private readonly ConcurrentQueue<Advert> queue = new ConcurrentQueue<Advert>();
        private readonly object gate = new object();
        private readonly Dictionary<ulong, int> perAddress = new Dictionary<ulong, int>();
        private long total;
        private long dropped;
        private string stopReason = "";

        public long Total { get { return Interlocked.Read(ref total); } }
        public long Dropped { get { return Interlocked.Read(ref dropped); } }
        public string StopReason { get { return stopReason; } }
        public int Pending { get { return queue.Count; } }

        public string Status
        {
            get
            {
                BluetoothLEAdvertisementWatcher w = watcher;
                if (w == null) { return "None"; }
                try { return w.Status.ToString(); } catch (Exception) { return "Unknown"; }
            }
        }

        public void Start()
        {
            BluetoothLEAdvertisementWatcher w = new BluetoothLEAdvertisementWatcher();
            w.ScanningMode = BluetoothLEScanningMode.Active;
            w.Received += OnReceived;
            w.Stopped += OnStopped;
            watcher = w;
            try { w.Start(); }
            catch (Exception)
            {
                try { w.Received -= OnReceived; } catch (Exception) { }
                try { w.Stopped -= OnStopped; } catch (Exception) { }
                watcher = null;
                throw;
            }
        }

        public void Stop()
        {
            BluetoothLEAdvertisementWatcher w = watcher;
            watcher = null;
            if (w == null) { return; }
            try { w.Received -= OnReceived; } catch (Exception) { }
            try { w.Stopped -= OnStopped; } catch (Exception) { }
            try { w.Stop(); } catch (Exception) { }
        }

        public Advert[] Drain(int max)
        {
            List<Advert> list = new List<Advert>();
            Advert a;
            while (list.Count < max && queue.TryDequeue(out a)) { list.Add(a); }
            lock (gate) { perAddress.Clear(); }
            return list.ToArray();
        }

        public void Clear()
        {
            Advert a;
            while (queue.TryDequeue(out a)) { }
        }

        private static byte[] ToBytes(IBuffer buffer)
        {
            if (buffer == null || buffer.Length == 0) { return new byte[0]; }
            byte[] data = new byte[buffer.Length];
            DataReader reader = DataReader.FromBuffer(buffer);
            reader.ReadBytes(data);
            return data;
        }

        private void OnReceived(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementReceivedEventArgs args)
        {
            try
            {
                Interlocked.Increment(ref total);
                if (queue.Count >= 3000) { Interlocked.Increment(ref dropped); return; }
                // a chatty device may only take a few places in the queue between two reads, so a crowd cannot starve the rest
                ulong address = args.BluetoothAddress;
                lock (gate)
                {
                    int seen;
                    perAddress.TryGetValue(address, out seen);
                    if (seen >= 6) { return; }
                    perAddress[address] = seen + 1;
                    if (perAddress.Count > 4000) { perAddress.Clear(); }
                }
                Advert ad = new Advert();
                ad.Address = address;
                ad.Rssi = args.RawSignalStrengthInDBm;
                BluetoothLEAdvertisement adv = args.Advertisement;
                string name = adv.LocalName;
                ad.Name = (name == null) ? "" : name;

                List<string> uuids = new List<string>();
                foreach (Guid g in adv.ServiceUuids) { uuids.Add(g.ToString().ToLowerInvariant()); }
                ad.Uuids = uuids.ToArray();

                List<int> companies = new List<int>();
                List<int> firsts = new List<int>();
                foreach (BluetoothLEManufacturerData m in adv.ManufacturerData)
                {
                    int first = -1;
                    try { byte[] b = ToBytes(m.Data); if (b.Length > 0) { first = b[0]; } } catch (Exception) { }
                    companies.Add(m.CompanyId);
                    firsts.Add(first);
                }
                ad.Companies = companies.ToArray();
                ad.FirstBytes = firsts.ToArray();

                foreach (BluetoothLEAdvertisementDataSection s in adv.DataSections)
                {
                    int type = s.DataType;
                    if (type != 25 && type != 22) { continue; }
                    try
                    {
                        byte[] b = ToBytes(s.Data);
                        if (type == 25 && b.Length >= 2) { ad.Appearance = b[0] + (256 * b[1]); }
                        if (type == 22 && b.Length >= 2 && b[0] == 44 && b[1] == 254) { ad.FastPair = true; }
                    }
                    catch (Exception) { }
                }
                queue.Enqueue(ad);
            }
            catch (Exception) { }
        }

        private void OnStopped(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementWatcherStoppedEventArgs args)
        {
            try { stopReason = args.Error.ToString(); } catch (Exception) { stopReason = "stopped"; }
        }
    }
}
'@

# Compiles the listener once per session. Returns $true when the type is available.
function Initialize-BleListener {
    if ('NicellBle.Listener' -as [type]) { return $true }
    # one failed build is final for this session: do not start the compiler again on every scan
    if ($script:Ble.Build -eq 'failed') { $script:Ble.Note = [string]$script:Ble.FailNote; return $false }
    $meta = Join-Path $env:SystemRoot 'System32\WinMetadata'
    $winmd = @()
    foreach ($n in @('Windows.Devices.winmd', 'Windows.Foundation.winmd', 'Windows.Storage.winmd')) {
        $p = Join-Path $meta $n
        if (-not (Test-Path -LiteralPath $p)) { $script:Ble.Note = ('Windows metadata file missing: ' + $n); $script:Ble.FailNote = $script:Ble.Note; $script:Ble.Build = 'failed'; return $false }
        $winmd += $p
    }
    $rt = [System.Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()
    $extra = @()
    foreach ($n in @('System.Runtime.dll', 'System.Runtime.InteropServices.WindowsRuntime.dll', 'System.Runtime.WindowsRuntime.dll', 'System.Collections.dll', 'System.Threading.dll')) {
        foreach ($dir in @($rt, (Join-Path $rt 'Facades'))) {
            $p = Join-Path $dir $n
            if (Test-Path -LiteralPath $p) { $extra += $p; break }
        }
    }
    # attempt B: Windows metadata plus the .NET facade assemblies (what Windows 11 needs); attempt A: metadata only
    $attempts = @(
        @{ Name = 'B'; Refs = @('System.dll', 'System.Core.dll') + $winmd + $extra },
        @{ Name = 'A'; Refs = @('System.dll', 'System.Core.dll') + $winmd }
    )
    $notes = @()
    foreach ($t in $attempts) {
        $ev = $null
        try {
            $cp = New-Object System.CodeDom.Compiler.CompilerParameters
            $cp.GenerateInMemory = $true
            $cp.IncludeDebugInformation = $false
            $cp.TreatWarningsAsErrors = $false
            foreach ($r in $t.Refs) { [void]$cp.ReferencedAssemblies.Add([string]$r) }
            Add-Type -TypeDefinition $script:BleListenerSource -CompilerParameters $cp -ErrorAction SilentlyContinue -ErrorVariable ev
        } catch { $ev = @($_) }
        if ('NicellBle.Listener' -as [type]) {
            $script:Ble.Build = [string]$t.Name
            return $true
        }
        $msgs = @(@($ev) | Where-Object { $_ } | ForEach-Object { ([string]$_.Exception.Message) -replace '^.*\(\d+\)\s*:\s*', '' } | Select-Object -Unique | Select-Object -First 3)
        $notes += ('{0}: {1}' -f $t.Name, ($msgs -join ' / '))
    }
    $script:Ble.Note = ('could not build the Bluetooth listener (' + ($notes -join ' || ') + ')')
    $script:Ble.FailNote = $script:Ble.Note
    $script:Ble.Build = 'failed'
    return $false
}

function Start-BleWatch {
    $script:Ble.Mode = 'off'
    $script:Ble.Note = ''
    try {
        if (-not (Initialize-BleListener)) {
            Add-Err 'Start-BleWatch.build' $script:Ble.Note
            return
        }
        if ($script:Ble.Listener) { try { $script:Ble.Listener.Stop() } catch { } }
        $l = New-Object NicellBle.Listener
        $l.Start()
        $script:Ble.Listener = $l
        $script:Ble.Since = Get-Date
        $script:Ble.Mode = 'events'
    } catch {
        Add-Err 'Start-BleWatch' $_
        $m = [string]$_.Exception.Message
        if ($_.Exception.InnerException) { $m = [string]$_.Exception.InnerException.Message }
        $script:Ble.Note = $m
    }
}

function Stop-BleWatch {
    try {
        if ($script:Ble.Listener) { $script:Ble.Listener.Stop() }
    } catch { }
    $script:Ble.Listener = $null
    $script:Ble.Watcher = $null
    $script:Ble.Mode = 'off'
}

function Get-BleTypeLabel {
    param($D)
    $cat = [int]([int]$D.Appearance -shr 6)
    if ($cat -eq 15) {
        if ([int]$D.Appearance -eq 961) { return 'keyboard' }
        if ([int]$D.Appearance -eq 962) { return 'mouse' }
        return 'input device'
    }
    if ($cat -eq 1) { return 'phone' }
    if ($cat -eq 2) { return 'computer' }
    if ($cat -eq 3) { return 'watch' }
    if (($cat -eq 33) -or ($cat -eq 34) -or ($cat -eq 37)) { return 'audio' }
    if ($D.Uuids.ContainsKey('1812')) { return 'input device' }
    foreach ($m in @($D.Mfg.Keys)) {
        if ($script:BleMakers.ContainsKey([int]$m)) { return [string]$script:BleMakers[[int]$m] }
    }
    return ''
}

# Forgets devices that have gone quiet; hard cap so a flood cannot grow the table without limit.
function Remove-StaleBle {
    param($Now)
    $cut = $Now.AddSeconds(-90)
    foreach ($k in @($script:Ble.Devices.Keys)) {
        if ($script:Ble.Devices[$k].Last -lt $cut) { $script:Ble.Devices.Remove($k) }
    }
    if ($script:Ble.Devices.Count -gt 500) {
        $old = @($script:Ble.Devices.Values | Sort-Object { $_.Last } | Select-Object -First ($script:Ble.Devices.Count - 400))
        foreach ($o in $old) { $script:Ble.Devices.Remove([string]$o.Addr) }
    }
}

# Pulls queued Bluetooth advertisements into the device table. Cheap, and capped so a flood cannot stall the app.
function Read-BleEvents {
    $stat = @{ Events = 0; NewAddrs = 0; NewPair = 0; NewFast = 0 }
    if ($script:Ble.Mode -ne 'events') { return $stat }
    if (-not $script:Ble.Listener) { return $stat }
    $evs = @($script:Ble.Listener.Drain(900))
    try {
        $script:Ble.Total = [int64]$script:Ble.Listener.Total
        $script:Ble.Dropped = [int64]$script:Ble.Listener.Dropped
    } catch { }
    $now = Get-Date
    if ($evs.Count -eq 0) { Remove-StaleBle $now; return $stat }
    $warm = [bool]($script:Ble.Since -and (($now - $script:Ble.Since).TotalSeconds -lt 30))
    $stat.Events = $evs.Count
    for ($i = 0; $i -lt $evs.Count; $i++) {
        try {
            $a = $evs[$i]
            if ($null -eq $a) { continue }
            $addr = ('{0:X12}' -f [uint64]$a.Address)
            $d = $script:Ble.Devices[$addr]
            $isNew = $false
            if ($null -eq $d) {
                $d = @{ Addr = $addr; Name = ''; Rssi = -127; First = $now; Last = $now; Count = 0; Uuids = @{}; Mfg = @{}; Appearance = 0; Kinds = @{}; Tags = @{} }
                $script:Ble.Devices[$addr] = $d
                $isNew = $true
                if (-not $warm) { $stat.NewAddrs++ }
            }
            $d.Last = $now
            $d.Count = [int]$d.Count + 1
            $rs = [int]$a.Rssi
            if (($rs -le 0) -and ($rs -ge -127)) { $d.Rssi = $rs }
            $nm = [string]$a.Name
            if ($nm) { $d.Name = $nm }
            foreach ($u in @($a.Uuids)) {
                $us = [string]$u
                if ($us.EndsWith('-0000-1000-8000-00805f9b34fb')) { $d.Uuids[$us.Substring(4, 4)] = 1 }
            }
            $cos = @($a.Companies)
            $fbs = @($a.FirstBytes)
            for ($c = 0; $c -lt $cos.Count; $c++) {
                $cid = [int]$cos[$c]
                $d.Mfg[$cid] = 1
                $t0 = -1
                if ($c -lt $fbs.Count) { $t0 = [int]$fbs[$c] }
                if ($cid -eq 76) {
                    if (($t0 -eq 7) -or ($t0 -eq 15)) { $d.Kinds['applepair'] = 1 }
                    elseif ($t0 -eq 18) { $d.Kinds['findmy'] = 1 }
                } elseif (($cid -eq 6) -and ($t0 -eq 3)) {
                    $d.Kinds['swiftpair'] = 1
                }
            }
            if ([int]$a.Appearance -gt 0) { $d.Appearance = [int]$a.Appearance }
            if ($a.FastPair) { $d.Kinds['fastpair'] = 1 }
            # tags
            if (($d.Name -match '^(?i)flipper(\s|$)') -or $d.Uuids.ContainsKey('3081') -or $d.Uuids.ContainsKey('3082') -or $d.Uuids.ContainsKey('3083')) { $d.Tags['FLIPPER'] = 1 }
            if ($d.Uuids.ContainsKey('1812') -or ([int]([int]$d.Appearance -shr 6) -eq 15)) {
                if (@(962, 963, 964, 965, 967, 968) -notcontains [int]$d.Appearance) { $d.Tags['KEYBOARD'] = 1 }
            }
            if ($d.Name -and ($d.Name -match $script:ToolNameRx)) { $d.Tags['TOOL'] = 1 }
            if ($isNew -and (-not $warm)) {
                if ($d.Kinds.ContainsKey('applepair')) { $stat.NewPair++ }
                if ($d.Kinds.ContainsKey('fastpair')) { $stat.NewFast++ }
            }
        } catch { Add-Err 'Read-BleEvents' $_ }
    }
    Remove-StaleBle $now
    return $stat
}

# Rows for the Bluetooth radar: flagged devices first, then strongest signal.
function Get-BleRadarRows {
    param($PairedAddrs)
    $rows = @()
    foreach ($d in @($script:Ble.Devices.Values)) {
        if (-not $d) { continue }
        $flag = ''
        $rank = 0
        if ($d.Tags.ContainsKey('FLIPPER')) { $flag = 'FLIPPER'; $rank = 3 }
        elseif ($d.Tags.ContainsKey('TOOL')) { $flag = 'TOOL'; $rank = 3 }
        elseif ($d.Tags.ContainsKey('KEYBOARD') -and (@($PairedAddrs) -notcontains [string]$d.Addr)) { $flag = 'KEYBD'; $rank = 2 }
        elseif ($d.Kinds.ContainsKey('swiftpair')) { $flag = 'PAIR?'; $rank = 1 }
        $name = [string]$d.Name
        $type = Get-BleTypeLabel $d
        if (-not $name) {
            if ($type) { $name = '(' + $type + ' device)' } else { $name = '(unnamed)' }
        }
        $rows += @{ Name = $name; Rssi = [int]$d.Rssi; Type = $type; Flag = $flag; Rank = $rank; Addr = [string]$d.Addr }
    }
    return @($rows | Sort-Object { (-1000 * [int]$_.Rank) - [int]$_.Rssi })
}

# ----------------------------------------------------------------------------
# Keyboards (BadUSB / BadKB show up here), open ports
# ----------------------------------------------------------------------------
function Get-Keyboards {
    $list = @()
    try {
        foreach ($k in @(Get-CimInstance -ClassName Win32_Keyboard -ErrorAction Stop)) {
            $id = [string]$k.PNPDeviceID
            $bus = 'Other'
            $vid = ''
            $sus = $false
            if ($id -match '\{00001124-') { $bus = 'Bluetooth' }
            elseif ($id -match '\{00001812-') { $bus = 'Bluetooth LE' }
            elseif ($id -match 'VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})') {
                $bus = 'USB'
                $vid = ($Matches[1] + ':' + $Matches[2]).ToUpper()
                $sus = [bool]($script:HobbyVids -contains $Matches[1].ToUpper())
            } elseif ($id -match '^ACPI\\') { $bus = 'Built-in' }
            $list += @{ Id = $id; Name = [string]$k.Description; Bus = $bus; VidPid = $vid; Suspicious = $sus }
        }
    } catch { Add-Err 'Get-Keyboards' $_ }
    return $list
}

function Get-ListeningPorts {
    $out = @()
    try {
        $l = @(Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object { [string]$_.LocalAddress -notmatch '^(127\.|::1$)' } | Sort-Object LocalPort)
        $seen = @{}
        foreach ($c in $l) {
            $p = [int]$c.LocalPort
            if ($seen.ContainsKey($p)) { continue }
            $seen[$p] = 1
            $name = ''
            try { $name = [string](Get-Process -Id $c.OwningProcess -ErrorAction Stop).ProcessName } catch { }
            $label = ''
            if ($script:PortNames.ContainsKey($p)) { $label = [string]$script:PortNames[$p] }
            $out += @{ Port = $p; Proc = $name; Label = $label; Risky = [bool]($script:RiskyPorts -contains $p) }
        }
    } catch { Add-Err 'Get-ListeningPorts' $_ }
    return $out
}

# ----------------------------------------------------------------------------
# Is the network lying to us?
# ----------------------------------------------------------------------------
function Get-DhcpInfo {
    param([string]$IfGuid)
    $o = @{ Server = ''; Domain = ''; Ip = '' }
    if (-not $IfGuid) { return $o }
    $k = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\' + $IfGuid
    $o.Server = [string](Get-RegValue $k 'DhcpServer')
    $o.Domain = [string](Get-RegValue $k 'DhcpDomain')
    $o.Ip = [string](Get-RegValue $k 'DhcpIPAddress')
    return $o
}

# Two names whose real addresses never change. A network that answers differently is forging DNS.
function Test-DnsCanary {
    $expect = @{ 'dns.google' = @('8.8.8.8', '8.8.4.4'); 'one.one.one.one' = @('1.1.1.1', '1.0.0.1') }
    $bad = @()
    $good = 0
    foreach ($n in @($expect.Keys)) {
        try {
            $ips = @(Resolve-DnsName -Name $n -Type A -DnsOnly -QuickTimeout -ErrorAction Stop | Where-Object { $_.IPAddress } | ForEach-Object { [string]$_.IPAddress })
            if ($ips.Count -eq 0) { continue }
            $wrong = @($ips | Where-Object { $expect[$n] -notcontains $_ })
            if ($wrong.Count -gt 0) { $bad += ('{0} answered {1}' -f $n, ($wrong -join ', ')) } else { $good++ }
        } catch { }
    }
    $state = 'fail'
    if ($bad.Count -gt 0) { $state = 'forged' } elseif ($good -gt 0) { $state = 'clean' }
    return @{ State = $state; Detail = ($bad -join '; ') }
}

# Well-known sites always bounce plain HTTP to HTTPS. If they suddenly serve a page over HTTP, something is stripping encryption.
function Test-HttpsUpgrade {
    $sites = @('github.com', 'www.wikipedia.org', 'www.cloudflare.com')
    $good = 0
    $plain = @()
    foreach ($h in $sites) {
        $resp = $null
        try {
            $req = [System.Net.WebRequest]::Create('http://' + $h + '/')
            $req.Timeout = 2500
            $req.AllowAutoRedirect = $false
            $req.Proxy = $null
            $req.Method = 'HEAD'
            $resp = $req.GetResponse()
            $code = [int]$resp.StatusCode
            $loc = [string]$resp.Headers['Location']
            if (($code -ge 300) -and ($code -lt 400) -and ($loc -match '^https://')) { $good++ }
            elseif (($code -ge 200) -and ($code -lt 300)) { $plain += $h }
        } catch { } finally {
            if ($resp) { try { $resp.Close() } catch { } }
        }
    }
    $state = 'unknown'
    if ($plain.Count -ge 2) { $state = 'stripped' } elseif ($good -ge 2) { $state = 'clean' }
    return @{ State = $state; Detail = ($plain -join ', ') }
}
