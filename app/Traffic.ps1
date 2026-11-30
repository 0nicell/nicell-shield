# Nicell Shield - live traffic: this PC's speed, and what each device on the network is sending to this PC or announcing.
#
# What it can see: packets to or from THIS PC, and broadcasts every device on the network receives anyway.
# What it never records: traffic between other devices and the internet. Those packets are discarded
# unread if they ever reach the adapter, and on Wi-Fi they normally do not.

$script:Traffic = @{
    Mode = 'off'; Note = ''; Sniffer = $null; Build = ''; Local = ''; Prefix = 24
    Peers = @{}; Inet = @{ In = 0.0; Out = 0.0; Hosts = 0 }
    Down = 0.0; Up = 0.0; Hist = (New-Object System.Collections.ArrayList)
    Nic = $null; NicId = ''; LastRx = [int64]-1; LastTx = [int64]-1; LastAt = $null; LastSnap = $null
    Rows = @(); Tick = 0; Demo = $false
}
# Broadcast / multicast ports and what they mean in plain words.
$script:CastNames = @{ 67 = 'DHCP'; 68 = 'DHCP'; 137 = 'NetBIOS names'; 138 = 'NetBIOS'; 1900 = 'device discovery'; 3702 = 'device discovery'; 5353 = 'mDNS names'; 5355 = 'name lookups'; 17500 = 'Dropbox sync'; 57621 = 'Spotify Connect'; 10001 = 'device discovery' }
# Ports an attacker looks for first.
$script:SensitivePorts = @(21, 22, 23, 135, 139, 445, 1433, 3306, 3389, 5900, 5985)

$script:TrafficSource = @'
using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using System.Threading;

namespace NicellNet
{
    public sealed class PeerRow
    {
        public string Ip;
        public bool Internet;
        public long BytesIn;
        public long BytesOut;
        public long BytesCast;
        public int PacketsIn;
        public int PacketsOut;
        public int PacketsCast;
        public int SynIn;
        public int Icmp;
        public int Hosts;
        public int[] PortsIn;
        public int[] CastPorts;
    }

    public sealed class Sniffer
    {
        private sealed class Acc
        {
            public long BytesIn;
            public long BytesOut;
            public long BytesCast;
            public int PacketsIn;
            public int PacketsOut;
            public int PacketsCast;
            public int SynIn;
            public int Icmp;
            public HashSet<int> PortsIn = new HashSet<int>();
            public HashSet<int> CastPorts = new HashSet<int>();
            public HashSet<uint> Hosts;
        }

        private readonly object gate = new object();
        private Dictionary<uint, Acc> acc = new Dictionary<uint, Acc>();
        private Socket sock;
        private Thread thread;
        private volatile bool running;
        private uint local;
        private uint mask;
        private uint bcast;
        private long total;
        private long ignored;
        private string error = "";
        private string mode = "";

        public long Total { get { return Interlocked.Read(ref total); } }
        public long Ignored { get { return Interlocked.Read(ref ignored); } }
        public string Error { get { return error; } }
        public string Mode { get { return mode; } }
        public bool Running { get { return running; } }

        private static uint ToUInt(IPAddress a)
        {
            byte[] b = a.GetAddressBytes();
            return ((uint)b[0] << 24) | ((uint)b[1] << 16) | ((uint)b[2] << 8) | (uint)b[3];
        }

        private static string ToText(uint v)
        {
            return ((v >> 24) & 255).ToString() + "." + ((v >> 16) & 255).ToString() + "." + ((v >> 8) & 255).ToString() + "." + (v & 255).ToString();
        }

        public void Initialize(string localAddress, int prefixLength)
        {
            IPAddress ip = IPAddress.Parse(localAddress);
            if (ip.AddressFamily != AddressFamily.InterNetwork) { throw new ArgumentException("an IPv4 address is needed"); }
            if (prefixLength < 1 || prefixLength > 32) { prefixLength = 24; }
            local = ToUInt(ip);
            mask = (prefixLength == 32) ? 0xFFFFFFFFu : ~(0xFFFFFFFFu >> prefixLength);
            bcast = local | ~mask;
        }

        public void Start(string localAddress, int prefixLength)
        {
            Stop();
            Initialize(localAddress, prefixLength);
            Socket s = new Socket(AddressFamily.InterNetwork, SocketType.Raw, ProtocolType.IP);
            try
            {
                s.Bind(new IPEndPoint(IPAddress.Parse(localAddress), 0));
                s.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.HeaderIncluded, true);
                s.ReceiveBufferSize = 1048576;
                s.ReceiveTimeout = 1000;
                byte[] outv = new byte[4];
                try
                {
                    // 3 = receive every IP packet this PC handles, without switching the adapter to promiscuous mode
                    s.IOControl(IOControlCode.ReceiveAll, new byte[] { 3, 0, 0, 0 }, outv);
                    mode = "ip-level";
                }
                catch (SocketException)
                {
                    s.IOControl(IOControlCode.ReceiveAll, new byte[] { 1, 0, 0, 0 }, outv);
                    mode = "all";
                }
            }
            catch (Exception)
            {
                try { s.Close(); } catch (Exception) { }
                throw;
            }
            error = "";
            sock = s;
            running = true;
            Thread t = new Thread(Loop);
            t.IsBackground = true;
            t.Name = "NicellTraffic";
            thread = t;
            t.Start();
        }

        public void Stop()
        {
            running = false;
            Socket s = sock;
            sock = null;
            if (s != null) { try { s.Close(); } catch (Exception) { } }
            Thread t = thread;
            thread = null;
            if (t != null) { try { t.Join(1500); } catch (Exception) { } }
        }

        private void Loop()
        {
            byte[] buf = new byte[65535];
            int errors = 0;
            while (running)
            {
                int n = 0;
                try
                {
                    Socket s = sock;
                    if (s == null) { break; }
                    n = s.Receive(buf, 0, buf.Length, SocketFlags.None);
                    errors = 0;
                }
                catch (SocketException ex)
                {
                    if (!running) { break; }
                    if (ex.SocketErrorCode == SocketError.TimedOut) { continue; }
                    if (ex.SocketErrorCode == SocketError.MessageSize) { continue; }
                    errors++;
                    if (errors > 20) { error = ex.SocketErrorCode.ToString(); break; }
                    continue;
                }
                catch (ObjectDisposedException) { break; }
                catch (Exception ex) { error = ex.Message; break; }
                if (n < 20) { continue; }
                try { Handle(buf, n); } catch (Exception) { }
            }
            running = false;
        }

        // Test hook: classify one packet exactly as a captured one would be.
        public void Feed(byte[] packet, int length)
        {
            if (packet == null || length < 20 || length > packet.Length) { return; }
            Handle(packet, length);
        }

        private bool IsLan(uint ip)
        {
            return (ip & mask) == (local & mask) && ip != bcast && ip != 0;
        }

        private Acc Get(uint ip)
        {
            uint key = ip;
            bool lan = IsLan(ip);
            if (!lan) { key = 0; }
            Acc a;
            if (!acc.TryGetValue(key, out a))
            {
                if (acc.Count >= 600) { return null; }
                a = new Acc();
                if (!lan) { a.Hosts = new HashSet<uint>(); }
                acc[key] = a;
            }
            if (!lan && a.Hosts.Count < 2000) { a.Hosts.Add(ip); }
            return a;
        }

        private void Handle(byte[] b, int n)
        {
            if ((b[0] >> 4) != 4) { return; }
            int ihl = (b[0] & 0x0F) * 4;
            if (ihl < 20 || ihl > n) { return; }
            int proto = b[9];
            uint src = ((uint)b[12] << 24) | ((uint)b[13] << 16) | ((uint)b[14] << 8) | (uint)b[15];
            uint dst = ((uint)b[16] << 24) | ((uint)b[17] << 16) | ((uint)b[18] << 8) | (uint)b[19];
            int frag = ((b[6] & 0x1F) << 8) | b[7];
            int dport = -1;
            int flags = 0;
            if (frag == 0 && (proto == 6 || proto == 17) && n >= ihl + 4)
            {
                dport = (b[ihl + 2] << 8) | b[ihl + 3];
                if (proto == 6 && n >= ihl + 14) { flags = b[ihl + 13]; }
            }
            bool cast = (dst == 0xFFFFFFFFu) || (dst == bcast) || ((dst >> 28) == 0xEu);
            Interlocked.Increment(ref total);
            lock (gate)
            {
                if (src == local)
                {
                    if (cast) { return; }
                    Acc a = Get(dst);
                    if (a == null) { return; }
                    a.BytesOut += n;
                    a.PacketsOut++;
                }
                else if (dst == local)
                {
                    Acc a = Get(src);
                    if (a == null) { return; }
                    a.BytesIn += n;
                    a.PacketsIn++;
                    if (a.Hosts == null)
                    {
                        // a device on this network talking straight to this PC
                        if (proto == 6 && (flags & 0x12) == 0x02 && dport >= 0)
                        {
                            a.SynIn++;
                            if (a.PortsIn.Count < 128) { a.PortsIn.Add(dport); }
                        }
                        else if (proto == 1) { a.Icmp++; }
                    }
                }
                else if (cast)
                {
                    if (!IsLan(src)) { return; }
                    Acc a = Get(src);
                    if (a == null) { return; }
                    a.BytesCast += n;
                    a.PacketsCast++;
                    if (dport >= 0 && a.CastPorts.Count < 32) { a.CastPorts.Add(dport); }
                }
                else
                {
                    // traffic between other devices: never recorded
                    Interlocked.Increment(ref ignored);
                }
            }
        }

        // Returns what was seen since the last call and starts a new interval.
        public PeerRow[] Snapshot()
        {
            Dictionary<uint, Acc> old;
            lock (gate)
            {
                old = acc;
                acc = new Dictionary<uint, Acc>();
            }
            List<PeerRow> rows = new List<PeerRow>();
            foreach (KeyValuePair<uint, Acc> kv in old)
            {
                Acc a = kv.Value;
                PeerRow r = new PeerRow();
                r.Internet = (a.Hosts != null);
                r.Ip = r.Internet ? "internet" : ToText(kv.Key);
                r.BytesIn = a.BytesIn;
                r.BytesOut = a.BytesOut;
                r.BytesCast = a.BytesCast;
                r.PacketsIn = a.PacketsIn;
                r.PacketsOut = a.PacketsOut;
                r.PacketsCast = a.PacketsCast;
                r.SynIn = a.SynIn;
                r.Icmp = a.Icmp;
                r.Hosts = r.Internet ? a.Hosts.Count : 0;
                int[] p = new int[a.PortsIn.Count];
                a.PortsIn.CopyTo(p);
                Array.Sort(p);
                r.PortsIn = p;
                int[] c = new int[a.CastPorts.Count];
                a.CastPorts.CopyTo(c);
                Array.Sort(c);
                r.CastPorts = c;
                rows.Add(r);
            }
            return rows.ToArray();
        }
    }
}
'@

function Initialize-TrafficSniffer {
    if ('NicellNet.Sniffer' -as [type]) { return $true }
    if ($script:Traffic.Build -eq 'failed') { return $false }
    $ev = $null
    try {
        Add-Type -TypeDefinition $script:TrafficSource -ReferencedAssemblies @('System.dll', 'System.Core.dll') -ErrorAction SilentlyContinue -ErrorVariable ev
    } catch { $ev = @($_) }
    if ('NicellNet.Sniffer' -as [type]) { $script:Traffic.Build = 'ok'; return $true }
    $msgs = @(@($ev) | Where-Object { $_ } | ForEach-Object { ([string]$_.Exception.Message) -replace '^.*\(\d+\)\s*:\s*', '' } | Select-Object -Unique | Select-Object -First 3)
    $script:Traffic.Note = ('could not build the traffic listener (' + ($msgs -join ' / ') + ')')
    $script:Traffic.Build = 'failed'
    return $false
}

function Format-Rate {
    param([double]$Bps)
    if ($Bps -ge 1000000) { return ('{0:N1} Mb/s' -f ($Bps / 1000000)) }
    if ($Bps -ge 1000) { return ('{0:N0} kb/s' -f ($Bps / 1000)) }
    if ($Bps -gt 0) { return '<1 kb/s' }
    return '0'
}

function Reset-TrafficState {
    $script:Traffic.Peers = @{}
    $script:Traffic.Inet = @{ In = 0.0; Out = 0.0; Hosts = 0 }
    $script:Traffic.Rows = @()
    $script:Traffic.LastSnap = $null
}

# Starts (or restarts, after a change of network) the per-device listener for the active adapter.
function Start-TrafficWatch {
    param($Ctx)
    $ip = ''
    $prefix = 24
    try {
        if ($Ctx -and $Ctx.IfIndex) {
            $a = @(Get-NetIPAddress -InterfaceIndex ([int]$Ctx.IfIndex) -AddressFamily IPv4 -ErrorAction Stop | Where-Object { [string]$_.IPAddress -notmatch '^169\.254\.' } | Select-Object -First 1)
            if ($a.Count -gt 0) { $ip = [string]$a[0].IPAddress; $prefix = [int]$a[0].PrefixLength }
        }
    } catch { Add-Err 'Start-TrafficWatch.address' $_ }

    # speed meter: works without administrator rights
    try {
        $guid = ''
        if ($Ctx) { $guid = [string]$Ctx.IfGuid }
        if ($guid -ne [string]$script:Traffic.NicId) {
            $script:Traffic.Nic = $null
            $script:Traffic.NicId = $guid
            $script:Traffic.LastRx = [int64]-1
            $script:Traffic.LastTx = [int64]-1
            $script:Traffic.Hist.Clear()
            $script:Traffic.Down = 0.0
            $script:Traffic.Up = 0.0
            if ($guid) {
                foreach ($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
                    if ([string]$n.Id -eq $guid) { $script:Traffic.Nic = $n; break }
                }
            }
        }
    } catch { Add-Err 'Start-TrafficWatch.nic' $_ }

    if ($script:Traffic.Demo) { return }
    if (-not $ip) {
        Stop-TrafficWatch
        $script:Traffic.Note = 'Not connected to a network.'
        return
    }
    if (($script:Traffic.Mode -eq 'live') -and ($script:Traffic.Local -eq $ip) -and $script:Traffic.Sniffer -and $script:Traffic.Sniffer.Running) { return }
    Stop-TrafficWatch
    $script:Traffic.Local = $ip
    $script:Traffic.Prefix = $prefix
    if (-not (Test-IsAdmin)) {
        $script:Traffic.Note = 'Per-device traffic needs administrator rights.'
        return
    }
    try {
        if (-not (Initialize-TrafficSniffer)) { Add-Err 'Start-TrafficWatch.build' $script:Traffic.Note; return }
        $s = New-Object NicellNet.Sniffer
        $s.Start($ip, $prefix)
        $script:Traffic.Sniffer = $s
        $script:Traffic.Mode = 'live'
        $script:Traffic.Note = ''
        $script:Traffic.LastSnap = Get-Date
    } catch {
        Add-Err 'Start-TrafficWatch' $_
        $m = [string]$_.Exception.Message
        if ($_.Exception.InnerException) { $m = [string]$_.Exception.InnerException.Message }
        $script:Traffic.Note = ('Per-device traffic is unavailable: ' + $m)
    }
}

function Stop-TrafficWatch {
    try { if ($script:Traffic.Sniffer) { $script:Traffic.Sniffer.Stop() } } catch { }
    $script:Traffic.Sniffer = $null
    $script:Traffic.Mode = 'off'
    Reset-TrafficState
}

# This PC's download / upload speed from the adapter's own byte counters (every protocol, IPv4 and IPv6).
function Update-TrafficSpeed {
    $nic = $script:Traffic.Nic
    if (-not $nic) { return }
    try {
        $st = $nic.GetIPStatistics()
        $rx = [int64]$st.BytesReceived
        $tx = [int64]$st.BytesSent
        $now = Get-Date
        if (($script:Traffic.LastRx -ge 0) -and $script:Traffic.LastAt) {
            $dt = ($now - $script:Traffic.LastAt).TotalSeconds
            if ($dt -ge 0.4) {
                $d = [double]($rx - $script:Traffic.LastRx)
                $u = [double]($tx - $script:Traffic.LastTx)
                if ($d -lt 0) { $d = 0 }
                if ($u -lt 0) { $u = 0 }
                $script:Traffic.Down = ($d * 8.0) / $dt
                $script:Traffic.Up = ($u * 8.0) / $dt
                [void]$script:Traffic.Hist.Add(@([double]$script:Traffic.Down, [double]$script:Traffic.Up))
                while ($script:Traffic.Hist.Count -gt 60) { $script:Traffic.Hist.RemoveAt(0) }
                $script:Traffic.LastRx = $rx
                $script:Traffic.LastTx = $tx
                $script:Traffic.LastAt = $now
            }
        } else {
            $script:Traffic.LastRx = $rx
            $script:Traffic.LastTx = $tx
            $script:Traffic.LastAt = $now
        }
    } catch { Add-Err 'Update-TrafficSpeed' $_ }
}

# Folds one interval of captured rows into the rolling per-device table.
function Add-TrafficInterval {
    param($Rows, [double]$Seconds)
    if ($Seconds -lt 0.5) { $Seconds = 0.5 }
    $now = Get-Date
    foreach ($p in @($script:Traffic.Peers.Values)) { $p.RateIn = 0.0; $p.RateOut = 0.0; $p.RateCast = 0.0 }
    $script:Traffic.Inet = @{ In = 0.0; Out = 0.0; Hosts = 0 }
    foreach ($r in @($Rows)) {
        if (-not $r) { continue }
        if ($r.Internet) {
            $script:Traffic.Inet = @{ In = ([double]$r.BytesIn * 8.0) / $Seconds; Out = ([double]$r.BytesOut * 8.0) / $Seconds; Hosts = [int]$r.Hosts }
            continue
        }
        $ip = [string]$r.Ip
        $p = $script:Traffic.Peers[$ip]
        if ($null -eq $p) {
            if ($script:Traffic.Peers.Count -ge 400) { continue }
            $p = @{ Ip = $ip; RateIn = 0.0; RateOut = 0.0; RateCast = 0.0; First = $now; Last = $now; Ports = @{}; Cast = @{}; Icmp = 0 }
            $script:Traffic.Peers[$ip] = $p
        }
        $p.Last = $now
        $p.RateIn = ([double]$r.BytesIn * 8.0) / $Seconds
        $p.RateOut = ([double]$r.BytesOut * 8.0) / $Seconds
        $p.RateCast = ([double]$r.BytesCast * 8.0) / $Seconds
        foreach ($port in @($r.PortsIn)) { $p.Ports[[int]$port] = $now }
        foreach ($port in @($r.CastPorts)) { $p.Cast[[int]$port] = $now }
    }
    # forget what is no longer current: connection attempts after 60 s, announcements after 30 s, silent devices after 5 min
    $cutPorts = $now.AddSeconds(-60)
    $cutCast = $now.AddSeconds(-30)
    $cutPeer = $now.AddMinutes(-5)
    foreach ($k in @($script:Traffic.Peers.Keys)) {
        $p = $script:Traffic.Peers[$k]
        foreach ($port in @($p.Ports.Keys)) { if ($p.Ports[$port] -lt $cutPorts) { $p.Ports.Remove($port) } }
        foreach ($port in @($p.Cast.Keys)) { if ($p.Cast[$port] -lt $cutCast) { $p.Cast.Remove($port) } }
        if ($p.Last -lt $cutPeer) { $script:Traffic.Peers.Remove($k) }
    }
}

function Update-TrafficPeers {
    if ($script:Traffic.Demo) { return }
    $s = $script:Traffic.Sniffer
    if (($script:Traffic.Mode -ne 'live') -or (-not $s)) { return }
    try {
        if ((-not $s.Running) -and $s.Error) {
            $why = [string]$s.Error
            Stop-TrafficWatch
            $script:Traffic.Note = ('Per-device traffic stopped: ' + $why)
            return
        }
        $now = Get-Date
        $dt = 2.0
        if ($script:Traffic.LastSnap) { $dt = ($now - $script:Traffic.LastSnap).TotalSeconds }
        $script:Traffic.LastSnap = $now
        Add-TrafficInterval -Rows @($s.Snapshot()) -Seconds $dt
    } catch { Add-Err 'Update-TrafficPeers' $_ }
}

# A device that tries many different doors on this PC within a minute is scanning it.
function Get-TrafficScanners {
    $out = @()
    foreach ($p in @($script:Traffic.Peers.Values)) {
        if (-not $p) { continue }
        $ports = @($p.Ports.Keys | ForEach-Object { [int]$_ } | Sort-Object)
        if ($ports.Count -eq 0) { continue }
        $sens = @($ports | Where-Object { $script:SensitivePorts -contains $_ })
        if (($ports.Count -ge 6) -or ($sens.Count -ge 3)) { $out += @{ Ip = [string]$p.Ip; Ports = $ports; Sensitive = $sens } }
    }
    return $out
}

# One row per device for the panel: the router, anything flagged, then the busiest.
function Get-TrafficRows {
    $rows = @()
    $gw = ''
    $gm = ''
    if ($script:Last) { $gw = [string]$script:Last.Audit.Net.Gateway; $gm = [string]$script:Last.Audit.Net.GatewayMac }
    $macs = @{}
    foreach ($d in @(@($script:Feed.Lan) | Where-Object { $_ })) { $macs[[string]$d.Ip] = [string]$d.Mac }
    $ips = @{}
    foreach ($k in @($macs.Keys)) { $ips[$k] = 1 }
    foreach ($k in @($script:Traffic.Peers.Keys)) { $ips[[string]$k] = 1 }
    $scan = @{}
    foreach ($s in @(Get-TrafficScanners)) { $scan[[string]$s.Ip] = $s }
    foreach ($ip in @($ips.Keys)) {
        if ($ip -eq [string]$script:Traffic.Local) { continue }
        $p = $script:Traffic.Peers[$ip]
        $mac = [string]$macs[$ip]
        $row = @{ Ip = $ip; Tag = ''; Doing = 'quiet'; Rate = 0.0; Level = 0; Kind = 'quiet'; Rank = 0 }
        if ($ip -eq $gw) { $row.Tag = 'ROUTER'; $row.Rank = 5 }
        elseif ($gm -and $mac -and ($mac -eq $gm)) { $row.Tag = 'SAME AS ROUTER'; $row.Kind = 'warn'; $row.Rank = 8 }
        $direct = 0.0
        $cast = 0.0
        if ($p) { $direct = [double]$p.RateIn + [double]$p.RateOut; $cast = [double]$p.RateCast }
        if ($scan.ContainsKey($ip)) {
            $s = $scan[$ip]
            $row.Tag = 'PROBING'
            $row.Kind = 'risk'
            $row.Rank = 10
            $row.Doing = ('tried {0} ports on this PC: {1}' -f @($s.Ports).Count, (@($s.Ports | Select-Object -First 5) -join ' '))
            $row.Rate = $direct
        } elseif ($ip -eq $gw) {
            $inet = [double]$script:Traffic.Inet.In + [double]$script:Traffic.Inet.Out
            $row.Rate = $inet + $direct
            if ($row.Rate -gt 0) {
                $row.Kind = 'ok'
                $row.Doing = 'your internet traffic'
                if ([int]$script:Traffic.Inet.Hosts -gt 0) { $row.Doing = ('your internet traffic, {0} servers' -f [int]$script:Traffic.Inet.Hosts) }
            } else { $row.Doing = 'idle' }
        } elseif ($p -and ($p.Ports.Count -gt 0)) {
            $first = [int](@($p.Ports.Keys | Sort-Object)[0])
            $nm = ''
            if ($script:PortNames -and $script:PortNames.ContainsKey($first)) { $nm = ' ' + [string]$script:PortNames[$first] }
            $row.Kind = 'warn'
            $row.Rank = 7
            $row.Doing = ('connecting to this PC, port {0}{1}' -f $first, $nm)
            $row.Rate = $direct
        } elseif ($direct -gt 0) {
            $row.Kind = 'ok'
            $row.Rank = 3
            $row.Doing = 'exchanging data with this PC'
            $row.Rate = $direct
        } elseif ($p -and (($cast -gt 0) -or ($p.Cast.Count -gt 0))) {
            $kinds = @($p.Cast.Keys | ForEach-Object { if ($script:CastNames.ContainsKey([int]$_)) { [string]$script:CastNames[[int]$_] } } | Select-Object -Unique | Select-Object -First 2)
            $row.Kind = 'info'
            $row.Rank = 1
            $row.Doing = 'announcing itself'
            if ($kinds.Count -gt 0) { $row.Doing = ('announcing itself: ' + ($kinds -join ', ')) }
            $row.Rate = $cast
        }
        $r = [double]$row.Rate
        if ($r -ge 1000000) { $row.Level = 4 } elseif ($r -ge 100000) { $row.Level = 3 } elseif ($r -ge 5000) { $row.Level = 2 } elseif ($r -gt 0) { $row.Level = 1 }
        $rows += $row
    }
    return @($rows | Sort-Object { -1 * [int]$_.Rank }, { -1 * [double]$_.Rate }, { [string]$_.Ip })
}

# Called once a second by the dashboard clock: speed every second, devices every other second.
function Invoke-TrafficTick {
    $script:Traffic.Tick = [int]$script:Traffic.Tick + 1
    if (-not $script:Traffic.Demo) {
        Update-TrafficSpeed
        if (($script:Traffic.Tick % 2) -eq 0) { Update-TrafficPeers }
    }
    if ((-not $script:Traffic.Demo) -and (($script:Traffic.Tick % 2) -eq 0)) {
        try { $script:Traffic.Rows = @(Get-TrafficRows) } catch { Add-Err 'Invoke-TrafficTick.rows' $_ }
    }
}

# Raises or clears the port-scan alert. Called from the monitor loop.
function Update-TrafficDetector {
    if ($script:Traffic.Mode -ne 'live') {
        $why = 'Needs the live traffic listener, which is not running.'
        if ($script:Traffic.Note) { $why = [string]$script:Traffic.Note }
        Set-DetScan 'scan' 'OFF' $why
        Clear-Alert 'scan'
        return
    }
    Set-DetScan 'scan' 'CLEAR' 'Counts connection attempts that reach this PC. While Windows Firewall blocks incoming connections (the Shield does that), attempts are dropped before they can be counted - and before they can do anything.'
    $sc = @(Get-TrafficScanners)
    if ($sc.Count -gt 0) {
        $s = $sc[0]
        $list = (@($s.Ports | Select-Object -First 12) -join ' ')
        Add-Alert 'scan' 'WARN' 'Port scan' ('{0} tried {1} different ports on this PC within a minute ({2}). Something on that device is looking for a way in. Incoming connections are blocked while the Shield is on; if this is not your own network, think about leaving it.' -f [string]$s.Ip, @($s.Ports).Count, $list)
    } else {
        Clear-Alert 'scan'
    }
}
