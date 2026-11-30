# Nicell Shield - engine: helpers, saved state, network reading, scan, shield on/off, encrypted DNS.
# (Carried over from WiFi Shield 1.0, which was verified on Windows 11.)

# ----------------------------------------------------------------------------
# Small helpers
# ----------------------------------------------------------------------------
function Add-Err {
    param([string]$Where, $Err)
    $m = ''
    try { $m = [string]$Err.Exception.Message } catch { $m = [string]$Err }
    if (-not $m) { $m = [string]$Err }
    [void]$script:Errors.Add(('{0} :: {1}' -f $Where, $m))
    if ($script:Errors.Count -gt 300) { $script:Errors.RemoveAt(0) }
}

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    try { [System.IO.File]::AppendAllText($script:LogFile, ($line + "`r`n"), [System.Text.Encoding]::UTF8) } catch { }
    if ($null -ne $script:FeedSink) {
        try { & $script:FeedSink $Level $Message } catch { }
    }
}

function Initialize-Log {
    try {
        if ($script:Installed -and (Test-IsAdmin)) { Initialize-DataDir }
        [System.IO.File]::AppendAllText($script:LogFile, '', [System.Text.Encoding]::UTF8)
    } catch {
        $script:LogFile = Join-Path $env:TEMP 'NicellShield.log'
    }
    try {
        $fi = New-Object System.IO.FileInfo($script:LogFile)
        if ($fi.Exists -and $fi.Length -gt 1048576) {
            $old = $script:LogFile + '.old'
            if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue }
            Move-Item -LiteralPath $script:LogFile -Destination $old -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}

function Test-IsAdmin {
    try {
        $id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = New-Object System.Security.Principal.WindowsPrincipal($id)
        return $pr.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Test-Cmd {
    param([string]$Name)
    return [bool](Get-Command -Name $Name -ErrorAction Ignore)
}

function Get-PsExe {
    $p = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if ([System.Environment]::Is64BitOperatingSystem -and -not [System.Environment]::Is64BitProcess) {
        $n = Join-Path $env:SystemRoot 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
        if (Test-Path -LiteralPath $n) { $p = $n }
    }
    return $p
}

function Show-Msg {
    param([string]$Text, [string]$Kind = 'Information')
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $icon = [System.Windows.Forms.MessageBoxIcon]::Information
        if ($Kind -eq 'Warning') { $icon = [System.Windows.Forms.MessageBoxIcon]::Warning }
        if ($Kind -eq 'Error') { $icon = [System.Windows.Forms.MessageBoxIcon]::Error }
        [void][System.Windows.Forms.MessageBox]::Show($Text, $script:AppName, [System.Windows.Forms.MessageBoxButtons]::OK, $icon)
    } catch { }
}

function Confirm-Msg {
    param([string]$Text)
    try {
        $r = [System.Windows.Forms.MessageBox]::Show($Text, $script:AppName, [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        return ($r -eq [System.Windows.Forms.DialogResult]::Yes)
    } catch { return $false }
}

# Runs a Windows command-line tool by full path and captures its output.
function Invoke-Native {
    param([string]$File, [string]$Arguments, [int]$TimeoutMs = 20000)
    $r = @{ ExitCode = -1; StdOut = ''; StdErr = '' }
    $p = $null
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $File
        $psi.Arguments = $Arguments
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        try {
            $oem = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage
            $psi.StandardOutputEncoding = [System.Text.Encoding]::GetEncoding($oem)
            $psi.StandardErrorEncoding = [System.Text.Encoding]::GetEncoding($oem)
        } catch { }
        $p = New-Object System.Diagnostics.Process
        $p.StartInfo = $psi
        [void]$p.Start()
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutMs)) {
            try { $p.Kill() } catch { }
            $r.StdErr = 'timed out'
            return $r
        }
        [void]$outTask.Wait(3000)
        [void]$errTask.Wait(3000)
        $r.StdOut = [string]$outTask.Result
        $r.StdErr = [string]$errTask.Result
        $r.ExitCode = [int]$p.ExitCode
    } catch {
        Add-Err ('Invoke-Native ' + $Arguments) $_
        $r.StdErr = [string]$_.Exception.Message
    } finally {
        if ($p) { try { $p.Dispose() } catch { } }
    }
    return $r
}

function Get-RegValue {
    param([string]$Path, [string]$Name)
    try {
        $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop
        return $item.$Name
    } catch { return $null }
}

function Set-RegDword {
    param([string]$Path, [string]$Name, [int]$Value)
    if ($script:Dry) { return }
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force -ErrorAction Stop -WhatIf:$script:Dry | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType DWord -Force -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
}

function Remove-RegValue {
    param([string]$Path, [string]$Name)
    if ($script:Dry) { return }
    try {
        if (Test-Path -LiteralPath $Path) { Remove-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue -WhatIf:$script:Dry }
    } catch { }
}

# Internet Settings key of the person at the keyboard (works even when the
# administrator account used for elevation is a different user).
function Get-UserInetKey {
    if ($script:UserInetKey) { return $script:UserInetKey }
    $key = 'Registry::HKEY_CURRENT_USER\' + $script:InetSub
    try {
        $u = [string](Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).UserName
        if ($u) {
            $acct = New-Object System.Security.Principal.NTAccount($u)
            $sid = $acct.Translate([System.Security.Principal.SecurityIdentifier]).Value
            $candidate = 'Registry::HKEY_USERS\' + $sid + '\' + $script:InetSub
            if (Test-Path -LiteralPath $candidate) { $key = $candidate }
        }
    } catch { Add-Err 'Get-UserInetKey' $_ }
    $script:UserInetKey = $key
    return $key
}

# ----------------------------------------------------------------------------
# Saved state (the "undo" information for Shield OFF)
# ----------------------------------------------------------------------------
function ConvertTo-HashtableDeep {
    param($Obj)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Management.Automation.PSCustomObject]) {
        $h = @{}
        foreach ($p in $Obj.PSObject.Properties) { $h[$p.Name] = ConvertTo-HashtableDeep $p.Value }
        return $h
    }
    if (($Obj -is [System.Collections.IEnumerable]) -and ($Obj -isnot [string])) {
        $arr = New-Object System.Collections.ArrayList
        foreach ($i in $Obj) { [void]$arr.Add((ConvertTo-HashtableDeep $i)) }
        return , $arr.ToArray()
    }
    return $Obj
}

function New-State {
    return @{ Version = 1; ShieldOn = $false; AppliedAt = ''; Firewall = $null; Wpad = $null; Categories = @(); AutoConnect = @(); Dns = $null }
}

function Get-State {
    $s = New-State
    try {
        $raw = $null
        if ($script:Dry) { $raw = $script:DryJson }
        elseif (Test-Path -LiteralPath $script:StateFile) {
            if (Test-TrustedOwner $script:StateFile) {
                $raw = [System.IO.File]::ReadAllText($script:StateFile)
            } elseif (-not $script:StateWarned) {
                $script:StateWarned = $true
                Write-Log 'The saved settings backup is not owned by an administrator, so it was ignored.' 'WARN'
            }
        }
        if ($raw -and $raw.Trim()) {
            $h = ConvertTo-HashtableDeep (ConvertFrom-Json -InputObject $raw -ErrorAction Stop)
            if ($h -is [hashtable]) {
                foreach ($k in @($h.Keys)) { $s[$k] = $h[$k] }
            }
        }
    } catch {
        Add-Err 'Get-State' $_
        Write-Log ('Could not read the saved settings backup: ' + $_.Exception.Message) 'WARN'
    }
    if ($null -eq $s.Categories) { $s.Categories = @() }
    if ($null -eq $s.AutoConnect) { $s.AutoConnect = @() }
    $s.ShieldOn = [bool]$s.ShieldOn
    return $s
}

# Only Administrators, SYSTEM or TrustedInstaller (or the administrator running the app right now) may own the
# settings backup. A file planted by a standard user is never read, because the app acts on it with admin rights.
function Test-TrustedOwner {
    param([string]$Path)
    try {
        $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
        $sid = [string]$acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        $ok = @('S-1-5-32-544', 'S-1-5-18', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
        if (Test-IsAdmin) { $ok += [string][System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
        return [bool]($ok -contains $sid)
    } catch { return $false }
}

function Initialize-DataDir {
    $dir = [string]$script:DataDir
    if (Test-Path -LiteralPath $dir) {
        $it = Get-Item -LiteralPath $dir -Force -ErrorAction Stop
        if (([int]$it.Attributes -band [int][System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw ('The settings folder ' + $dir + ' is a link to somewhere else, which is not allowed. Delete it and try again.')
        }
    } else {
        New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
    }
    if ((Test-IsAdmin) -and (-not $script:DataDirProtected)) {
        # A backup file that is already there but not admin-owned was not written by this app: set it aside.
        if ((Test-Path -LiteralPath $script:StateFile) -and (-not (Test-TrustedOwner $script:StateFile))) {
            try { Move-Item -LiteralPath $script:StateFile -Destination ($script:StateFile + '.rejected') -Force -ErrorAction Stop } catch { Remove-Item -LiteralPath $script:StateFile -Force -ErrorAction SilentlyContinue }
        }
        # Administrators own it and may change it; everyone else may only read.
        [void](Invoke-Native -File $script:Icacls -Arguments ('"{0}" /setowner *S-1-5-32-544 /T /C /Q' -f $dir))
        [void](Invoke-Native -File $script:Icacls -Arguments ('"{0}" /inheritance:r /grant:r "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-545:(OI)(CI)RX" /C /Q' -f $dir))
        [void](Invoke-Native -File $script:Icacls -Arguments ('"{0}\*" /reset /T /C /Q' -f $dir))
        $script:DataDirProtected = $true
    }
}

function Save-State {
    param($State)
    $json = ConvertTo-Json -InputObject $State -Depth 8
    if ($script:Dry) {
        $script:DryJson = $json
        return
    }
    Initialize-DataDir
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($script:StateFile, $json, $enc)
    # owned by Administrators whoever wrote it, so every administrator's copy of the app trusts it
    if (Test-IsAdmin) { [void](Invoke-Native -File $script:Icacls -Arguments ('"{0}" /setowner *S-1-5-32-544 /C /Q' -f $script:StateFile)) }
}

# ----------------------------------------------------------------------------
# Reading the network
# ----------------------------------------------------------------------------
function Test-IsWifi {
    param($Adapter)
    if (-not $Adapter) { return $false }
    if ([string]$Adapter.InterfaceType -eq '71') { return $true }
    if ([string]$Adapter.NdisPhysicalMedium -eq '9') { return $true }
    if ([string]$Adapter.PhysicalMediaType -match '802\.11|Wireless') { return $true }
    return $false
}

# The adapter we protect: connected Wi-Fi first, otherwise any connected physical adapter.
function Get-ActiveAdapter {
    $all = @()
    try {
        $all = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { [string]$_.Status -eq 'Up' })
    } catch {
        Add-Err 'Get-ActiveAdapter' $_
        return $null
    }
    if ($all.Count -eq 0) { return $null }
    foreach ($a in $all) { if (Test-IsWifi $a) { return $a } }
    return $all[0]
}

function Get-WifiLink {
    $o = @{ Ssid = ''; Bssid = ''; Ok = $false; Error = ''; Signal = -1; Channel = 0; Radio = ''; Band = ''; Rx = ''; Tx = '' }
    $r = Invoke-Native -File $script:Netsh -Arguments 'wlan show interfaces' -TimeoutMs 5000
    if ($r.ExitCode -ne 0) {
        $o.Error = ([string]$r.StdOut + ' ' + [string]$r.StdErr).Trim()
        if ($o.Error.Length -gt 200) { $o.Error = $o.Error.Substring(0, 200) }
        return $o
    }
    foreach ($line in ([string]$r.StdOut -split "`r?`n")) {
        if ((-not $o.Ssid) -and ($line -match '^\s*SSID\s*:\s?(.*)$')) {
            $o.Ssid = $Matches[1].Trim()
        } elseif ((-not $o.Bssid) -and ($line -match 'BSSID\s*:\s*([0-9A-Fa-f]{2}(?:[:\-][0-9A-Fa-f]{2}){5})')) {
            $o.Bssid = $Matches[1].ToUpper().Replace('-', ':')
        } elseif (($o.Signal -lt 0) -and ($line -match ':\s*(\d{1,3})%\s*$')) {
            $o.Signal = [int]$Matches[1]
        } elseif (($o.Channel -eq 0) -and ($line -match '^\s*Channel\s*:\s*(\d+)')) {
            $o.Channel = [int]$Matches[1]
        } elseif ((-not $o.Radio) -and ($line -match '^\s*Radio type\s*:\s*(.+)$')) {
            $o.Radio = $Matches[1].Trim()
        } elseif ((-not $o.Band) -and ($line -match '^\s*Band\s*:\s*(.+)$')) {
            $o.Band = $Matches[1].Trim()
        } elseif ((-not $o.Rx) -and ($line -match '^\s*Receive rate[^:]*:\s*([\d\.]+)')) {
            $o.Rx = $Matches[1]
        } elseif ((-not $o.Tx) -and ($line -match '^\s*Transmit rate[^:]*:\s*([\d\.]+)')) {
            $o.Tx = $Matches[1]
        }
    }
    if ($o.Bssid) { $o.Ok = $true }
    return $o
}

function Get-XmlText {
    param($Xml, [string[]]$Path)
    $xp = ''
    foreach ($seg in $Path) { $xp += "/*[local-name()='" + $seg + "']" }
    $n = $Xml.SelectSingleNode($xp)
    if ($n) { return [string]$n.InnerText.Trim() }
    return ''
}

# Saved Wi-Fi networks, read from an XML export (language independent). Keys stay encrypted.
function Get-WlanProfiles {
    $list = New-Object System.Collections.ArrayList
    $tmp = Join-Path $env:TEMP ('wfs_' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Path $tmp -Force -ErrorAction Stop | Out-Null
        [void](Invoke-Native -File $script:Netsh -Arguments ('wlan export profile folder="{0}"' -f $tmp))
        $files = @(Get-ChildItem -LiteralPath $tmp -Filter '*.xml' -ErrorAction SilentlyContinue)
        foreach ($f in $files) {
            try {
                $x = New-Object System.Xml.XmlDocument
                $x.Load($f.FullName)
                $n = Get-XmlText $x @('WLANProfile', 'name')
                if (-not $n) { continue }
                [void]$list.Add([pscustomobject]@{
                    Name = $n
                    Mode = (Get-XmlText $x @('WLANProfile', 'connectionMode'))
                    Auth = (Get-XmlText $x @('WLANProfile', 'MSM', 'security', 'authEncryption', 'authentication'))
                    Enc  = (Get-XmlText $x @('WLANProfile', 'MSM', 'security', 'authEncryption', 'encryption'))
                })
            } catch { Add-Err 'Get-WlanProfiles.parse' $_ }
        }
    } catch {
        Add-Err 'Get-WlanProfiles' $_
    } finally {
        try {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        } catch { }
    }
    return $list.ToArray()
}

function Test-OpenProfile {
    param($P)
    return (([string]$P.Auth).ToUpper() -eq 'OPEN' -and ([string]$P.Enc).ToUpper() -eq 'NONE')
}

function Get-SecurityLabel {
    param([string]$Auth, [string]$Enc)
    $a = $Auth.ToUpper()
    $e = $Enc.ToUpper()
    if ($a -eq 'OPEN' -and $e -eq 'NONE') { return @('OPEN network (no Wi-Fi encryption)', 'WARNING') }
    if ($a -eq 'OPEN' -or $a -eq 'SHARED') { return @('WEP (broken encryption)', 'WARNING') }
    if ($a -eq 'OWE') { return @('Enhanced Open / OWE (encrypted, no password)', 'OK') }
    if ($a -match '^WPA3') { return @('WPA3 (strong encryption)', 'OK') }
    if ($a -eq 'WPA2PSK') { return @('WPA2 with a shared password (anyone who knows the password can still snoop)', 'INFO') }
    if ($a -eq 'WPA2') { return @('WPA2-Enterprise (individual logins)', 'OK') }
    if ($a -match '^WPA') { return @('WPA (outdated encryption)', 'WARNING') }
    return @(('security type ' + $Auth), 'INFO')
}

function Get-Context {
    $c = @{ Adapter = $null; IfIndex = $null; IfAlias = ''; IfGuid = ''; IsWifi = $false; Profile = $null; NetName = '' }
    $c.Link = @{ Ssid = ''; Bssid = ''; Ok = $false; Error = '' }
    $ad = Get-ActiveAdapter
    if ($ad) {
        $c.Adapter = $ad
        $c.IfIndex = [int]$ad.InterfaceIndex
        $c.IfAlias = [string]$ad.Name
        $c.IfGuid = [string]$ad.InterfaceGuid
        $c.IsWifi = (Test-IsWifi $ad)
        if ($c.IsWifi) { $c.Link = Get-WifiLink }
        try {
            $c.Profile = Get-NetConnectionProfile -InterfaceIndex $c.IfIndex -ErrorAction Stop | Select-Object -First 1
        } catch { Add-Err 'Get-Context.profile' $_ }
        if ($c.Link.Ssid) { $c.NetName = [string]$c.Link.Ssid }
        elseif ($c.Profile) { $c.NetName = [string]$c.Profile.Name }
    }
    return $c
}

function ConvertTo-Mac {
    param([string]$Raw)
    $h = ($Raw -replace '[^0-9A-Fa-f]', '').ToUpper()
    if ($h.Length -ne 12) { return '' }
    return ($h -replace '(..)(?!$)', '$1:')
}

function Test-UnicastMac {
    param([string]$Mac)
    if (-not $Mac) { return $false }
    if ($Mac -eq '00:00:00:00:00:00' -or $Mac -eq 'FF:FF:FF:FF:FF:FF') { return $false }
    $first = [Convert]::ToInt32($Mac.Substring(0, 2), 16)
    return (($first -band 1) -eq 0)
}

function Test-HostIp {
    param([string]$Ip)
    $parts = $Ip.Split('.')
    if ($parts.Count -ne 4) { return $false }
    $a = 0
    if (-not [int]::TryParse($parts[0], [ref]$a)) { return $false }
    return ($a -ge 1 -and $a -lt 224)
}

# Router, router hardware address, DNS servers and extra routes for one adapter.
function Get-NetState {
    param([int]$IfIndex)
    $s = @{ Gateway = ''; GatewayMac = ''; SharedMacIps = @(); Dns = ''; Routes = @(); Neighbors = @() }
    try {
        $def = @(Get-NetRoute -InterfaceIndex $IfIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric)
        if ($def.Count -gt 0) { $s.Gateway = [string]$def[0].NextHop }
    } catch { Add-Err 'Get-NetState.gateway' $_ }

    if ($s.Gateway) {
        try {
            $nb = @(Get-NetNeighbor -InterfaceIndex $IfIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue)
            $valid = New-Object System.Collections.ArrayList
            foreach ($n in $nb) {
                if ([string]$n.State -notmatch 'Reachable|Stale|Delay|Probe|Permanent') { continue }
                $mac = ConvertTo-Mac ([string]$n.LinkLayerAddress)
                $ip = [string]$n.IPAddress
                if ((Test-UnicastMac $mac) -and (Test-HostIp $ip)) {
                    [void]$valid.Add(@{ Ip = $ip; Mac = $mac })
                }
            }
            foreach ($v in $valid) { if ($v.Ip -eq $s.Gateway) { $s.GatewayMac = $v.Mac } }
            $s.Neighbors = $valid.ToArray()
            if ($s.GatewayMac) {
                $shared = @($valid | Where-Object { $_.Mac -eq $s.GatewayMac -and $_.Ip -ne $s.Gateway } | ForEach-Object { $_.Ip } | Sort-Object)
                $s.SharedMacIps = $shared
            }
        } catch { Add-Err 'Get-NetState.neighbors' $_ }
    }

    try {
        $d = @(Get-DnsClientServerAddress -InterfaceIndex $IfIndex -ErrorAction SilentlyContinue | ForEach-Object { $_.ServerAddresses } | Where-Object { $_ -and ([string]$_ -notmatch '^fec0:0:0:ffff::') })
        $s.Dns = (@($d | Sort-Object -Unique) -join ', ')
    } catch { Add-Err 'Get-NetState.dns' $_ }

    try {
        $rt = @(Get-NetRoute -InterfaceIndex $IfIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { [string]$_.NextHop -ne '0.0.0.0' -and [string]$_.DestinationPrefix -ne '0.0.0.0/0' })
        $s.Routes = @($rt | ForEach-Object { ('{0} via {1}' -f $_.DestinationPrefix, $_.NextHop) } | Sort-Object -Unique)
    } catch { Add-Err 'Get-NetState.routes' $_ }
    return $s
}

function Get-WpadBlob {
    param([string]$UserKey)
    try {
        $netKey = ($UserKey -replace '^Registry::', '') + '\Connections'
        $v = [Microsoft.Win32.Registry]::GetValue($netKey, 'DefaultConnectionSettings', $null)
        if ($v -is [byte[]]) { return , $v }
    } catch { Add-Err 'Get-WpadBlob' $_ }
    return $null
}

# $true / $false = the "Automatically detect settings" bit; $null = not stored yet.
function Get-WpadBlobBit {
    param([string]$UserKey)
    $b = Get-WpadBlob $UserKey
    if ($null -ne $b -and $b.Length -gt 8) { return [bool]($b[8] -band 0x08) }
    return $null
}

function Set-WpadBlobBit {
    param([string]$UserKey, [bool]$On)
    $b = Get-WpadBlob $UserKey
    if ($null -eq $b -or $b.Length -le 8) { return }
    $copy = [byte[]]$b.Clone()
    if ($On) { $copy[8] = [byte]($copy[8] -bor 0x08) } else { $copy[8] = [byte]($copy[8] -band 0xF7) }
    if ($script:Dry) { return }
    $netKey = ($UserKey -replace '^Registry::', '') + '\Connections'
    [Microsoft.Win32.Registry]::SetValue($netKey, 'DefaultConnectionSettings', $copy, [Microsoft.Win32.RegistryValueKind]::Binary)
}

function Get-ProxyState {
    $k = Get-UserInetKey
    $en = Get-RegValue $k 'ProxyEnable'
    $sv = [string](Get-RegValue $k 'ProxyServer')
    $pac = [string](Get-RegValue $k 'AutoConfigURL')
    $p = @{ Enabled = $false; Server = $sv; Pac = $pac; Text = 'none' }
    if ($null -ne $en -and [int]$en -eq 1 -and $sv) { $p.Enabled = $true }
    $parts = @()
    if ($p.Enabled) { $parts += ('proxy server ' + $sv) }
    if ($pac) { $parts += ('setup script ' + $pac) }
    if ($parts.Count -gt 0) { $p.Text = ($parts -join '; ') }
    return $p
}

function Get-FwProfiles {
    param([switch]$Active)
    try {
        if ($Active) { return @(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop) }
        return @(Get-NetFirewallProfile -ErrorAction Stop)
    } catch {
        Add-Err 'Get-FwProfiles' $_
        return @()
    }
}

function Get-ThirdPartyFirewall {
    try {
        $p = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName 'FirewallProduct' -ErrorAction Stop)
        return (@($p | ForEach-Object { [string]$_.displayName } | Where-Object { $_ }) -join ', ')
    } catch { return '' }
}

# The five core protections and the facts behind them.
function Get-CoreInfo {
    param($Ctx)
    $i = @{ FwReadable = $false; FwOff = @(); Inbound = $false; Category = ''; LeakHave = 0; LeakWant = $script:LeakRules.Count; WpadUserOn = $true; DisableWpad = $false }
    $active = @(Get-FwProfiles -Active)
    if ($active.Count -gt 0) {
        $i.FwReadable = $true
        $i.FwOff = @($active | Where-Object { [string]$_.Enabled -ne 'True' } | ForEach-Object { [string]$_.Name })
        $pubA = $active | Where-Object { [string]$_.Name -eq 'Public' } | Select-Object -First 1
        $pubL = $null
        try { $pubL = Get-NetFirewallProfile -Name Public -ErrorAction Stop } catch { Add-Err 'Get-CoreInfo.publicProfile' $_ }
        $blockA = ($pubA -and ([string]$pubA.AllowInboundRules -eq 'False'))
        $blockL = ($pubL -and ([string]$pubL.AllowInboundRules -eq 'False'))
        $i.Inbound = [bool]($blockA -or $blockL)
    }
    if ($Ctx.Profile) { $i.Category = [string]$Ctx.Profile.NetworkCategory }
    try {
        $have = @(Get-NetFirewallRule -Name ($script:RulePrefix + 'Out-*') -ErrorAction SilentlyContinue | Where-Object { [string]$_.Enabled -eq 'True' -and [string]$_.Action -eq 'Block' })
        $i.LeakHave = $have.Count
    } catch { Add-Err 'Get-CoreInfo.rules' $_ }

    $uk = Get-UserInetKey
    $bit = Get-WpadBlobBit $uk
    $adw = Get-RegValue $uk 'AutoDetect'
    $on = $false
    if ($null -eq $bit -and $null -eq $adw) { $on = $true }
    if ($bit -eq $true) { $on = $true }
    if ($null -ne $adw -and [int]$adw -ne 0) { $on = $true }
    $i.WpadUserOn = $on
    $dw = Get-RegValue $script:WinHttpKey 'DisableWpad'
    $i.DisableWpad = ($null -ne $dw -and [int]$dw -eq 1)

    $core = [ordered]@{}
    $core['Firewall'] = [bool]($i.FwReadable -and $i.FwOff.Count -eq 0)
    $core['Public']   = [bool]((-not $Ctx.IfIndex) -or $i.Category -eq 'Public' -or $i.Category -eq 'DomainAuthenticated')
    $core['Inbound']  = [bool]$i.Inbound
    $core['Leak']     = [bool]($i.LeakHave -ge $i.LeakWant)
    $core['Wpad']     = [bool]((-not $i.WpadUserOn) -and $i.DisableWpad)
    $i.Core = $core
    $missing = @()
    foreach ($k in @($core.Keys)) { if (-not $core[$k]) { $missing += [string]$script:CoreNames[$k] } }
    $i.Missing = $missing
    $i.CoreOn = ($core.Count - $missing.Count)
    $i.CoreAll = ($missing.Count -eq 0)
    return $i
}

function Get-VpnInfo {
    $v = @{ FullTunnel = $false; Names = @(); Present = @() }
    $phys = @()
    try { $phys = @(Get-NetAdapter -Physical -ErrorAction Stop | ForEach-Object { [int]$_.InterfaceIndex }) } catch { Add-Err 'Get-VpnInfo.physical' $_ }
    if ($phys.Count -gt 0) {
        try {
            $wanted = @('0.0.0.0/0', '0.0.0.0/1', '128.0.0.0/1')
            $routes = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $wanted -contains [string]$_.DestinationPrefix })
            foreach ($r in $routes) {
                $idx = [int]$r.InterfaceIndex
                $alias = [string]$r.InterfaceAlias
                if (($phys -notcontains $idx) -and $alias -and ($alias -notmatch 'Loopback|vEthernet|Hyper-V|VMware|VirtualBox|WSL|Docker|Bluetooth')) {
                    $v.FullTunnel = $true
                    if ($v.Names -notcontains $alias) { $v.Names += $alias }
                }
            }
        } catch { Add-Err 'Get-VpnInfo.routes' $_ }
    }
    try {
        $rx = 'WireGuard|Wintun|TAP-|OpenVPN|VPN|AnyConnect|Forti|GlobalProtect|PANGP|Mullvad|Nord|Proton|Surfshark|Windscribe|Tailscale|ZeroTier|WARP'
        $ad = @(Get-NetAdapter -ErrorAction Stop | Where-Object { [string]$_.Status -eq 'Up' -and (([string]$_.Name + ' ' + [string]$_.InterfaceDescription) -match $rx) })
        foreach ($a in $ad) { if ($v.Present -notcontains [string]$a.Name) { $v.Present += [string]$a.Name } }
    } catch { Add-Err 'Get-VpnInfo.adapters' $_ }
    try {
        if (Test-Cmd 'Get-VpnConnection') {
            $c = @(Get-VpnConnection -ErrorAction SilentlyContinue | Where-Object { [string]$_.ConnectionStatus -eq 'Connected' })
            foreach ($x in $c) {
                $nm = [string]$x.Name
                if ($v.Present -notcontains $nm) { $v.Present += $nm }
                if (-not $x.SplitTunneling) {
                    $v.FullTunnel = $true
                    if ($v.Names -notcontains $nm) { $v.Names += $nm }
                }
            }
        }
    } catch { Add-Err 'Get-VpnInfo.builtin' $_ }
    return $v
}

function Get-AvInfo {
    $r = @{ Known = $false; Active = @(); Inactive = @() }
    try {
        $p = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName 'AntiVirusProduct' -ErrorAction Stop)
        foreach ($x in $p) {
            $r.Known = $true
            $st = [int64]$x.productState
            if (($st -band 0x1000) -ne 0) { $r.Active += [string]$x.displayName } else { $r.Inactive += [string]$x.displayName }
        }
    } catch { Add-Err 'Get-AvInfo' $_ }
    return $r
}

function Get-RemoteInfo {
    $r = @{ Rdp = $false; Shares = @(); Smb1 = $false }
    $deny = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections'
    if ($null -ne $deny -and [int]$deny -eq 0) { $r.Rdp = $true }
    try {
        if (Test-Cmd 'Get-SmbShare') {
            $r.Shares = @(Get-SmbShare -ErrorAction Stop | Where-Object { (-not $_.Special) -and ([string]$_.Name -notmatch '\$$') } | ForEach-Object { [string]$_.Name })
        }
    } catch { Add-Err 'Get-RemoteInfo.shares' $_ }
    try {
        if (Test-Cmd 'Get-SmbServerConfiguration') {
            $r.Smb1 = [bool](Get-SmbServerConfiguration -ErrorAction Stop).EnableSMB1Protocol
        }
    } catch { Add-Err 'Get-RemoteInfo.smb1' $_ }
    return $r
}

# 'open' = the real internet answered, 'portal' = something rewrote the reply, 'none' = no reply.
function Test-HttpProbe {
    $resp = $null
    try {
        $req = [System.Net.WebRequest]::Create('http://www.msftconnecttest.com/connecttest.txt')
        $req.Timeout = 3000
        $req.ReadWriteTimeout = 3000
        $req.AllowAutoRedirect = $false
        $req.Proxy = $null
        $resp = $req.GetResponse()
        $code = [int]$resp.StatusCode
        $sr = New-Object System.IO.StreamReader($resp.GetResponseStream())
        $body = [string]$sr.ReadToEnd()
        $sr.Dispose()
        if ($code -eq 200 -and $body.Trim() -eq 'Microsoft Connect Test') { return 'open' }
        return 'portal'
    } catch {
        $e = $_.Exception
        while ($e) {
            if ($e -is [System.Net.WebException]) {
                if ($e.Response) { return 'portal' }
                return 'none'
            }
            $e = $e.InnerException
        }
        return 'none'
    } finally {
        if ($resp) { try { $resp.Close() } catch { } }
    }
}

# 'ok' = certificate chain is genuine, 'invalid' = someone answered with a bad certificate, 'unreachable'.
function Test-TlsHost {
    param([string]$HostName)
    $client = $null
    $ssl = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect($HostName, 443, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne(4000, $false)) { return 'unreachable' }
        $client.EndConnect($iar)
        $client.ReceiveTimeout = 3500
        $client.SendTimeout = 3500
        $ssl = New-Object System.Net.Security.SslStream($client.GetStream(), $false)
        $ssl.AuthenticateAsClient($HostName, $null, [System.Security.Authentication.SslProtocols]::Tls12, $false)
        return 'ok'
    } catch {
        $e = $_.Exception
        while ($e) {
            if ($e -is [System.Security.Authentication.AuthenticationException]) { return 'invalid' }
            $e = $e.InnerException
        }
        return 'unreachable'
    } finally {
        if ($ssl) { try { $ssl.Dispose() } catch { } }
        if ($client) { try { $client.Close() } catch { } }
    }
}

# ----------------------------------------------------------------------------
# The scan: one row per check
# ----------------------------------------------------------------------------
function Add-Row {
    param($List, [string]$Status, [string]$Title, [string]$Detail, [string]$Why)
    [void]$List.Add([pscustomobject]@{ Status = $Status; Name = $Title; Detail = $Detail; Why = $Why })
}

function Get-Audit {
    param($Ctx, $State, [switch]$SkipInternet)
    $rows = New-Object System.Collections.ArrayList
    $connected = [bool]$Ctx.IfIndex
    $info = Get-CoreInfo -Ctx $Ctx
    $profiles = @(Get-WlanProfiles)
    $net = @{ Gateway = ''; GatewayMac = ''; SharedMacIps = @(); Dns = ''; Routes = @(); Neighbors = @() }
    if ($connected) { $net = Get-NetState -IfIndex $Ctx.IfIndex }
    $vpn = Get-VpnInfo
    $dnsOn = [bool]($State.Dns -and $State.Dns.Active)

    # 1. The network itself
    $why = 'On an open network every nearby device can read anything that is not encrypted, and an attacker can clone the network name (evil twin) so your laptop joins their hotspot instead.'
    if (-not $connected) {
        Add-Row $rows 'INFO' 'Network' 'Not connected to any network right now.' $why
    } elseif (-not $Ctx.IsWifi) {
        Add-Row $rows 'INFO' 'Network' ("Connected through '{0}' (not Wi-Fi). Wi-Fi specific checks are skipped." -f $Ctx.IfAlias) $why
    } else {
        $sec = @('security type unknown', 'INFO')
        $match = $profiles | Where-Object { [string]$_.Name -eq [string]$Ctx.NetName } | Select-Object -First 1
        if ($match) { $sec = @(Get-SecurityLabel ([string]$match.Auth) ([string]$match.Enc)) }
        $nm = [string]$Ctx.NetName
        if (-not $nm) { $nm = '(name unavailable)' }
        $detail = "'{0}' - {1}" -f $nm, $sec[0]
        if ($Ctx.Link.Bssid) { $detail += (' - access point ' + $Ctx.Link.Bssid) }
        elseif (-not $Ctx.Link.Ok) { $detail += ' - access point ID unavailable (turn on Windows Location services to enable evil-twin monitoring)' }
        Add-Row $rows ([string]$sec[1]) 'Wi-Fi network' $detail $why
    }

    # 2. Public / Private
    $why = 'Windows trusts "Private" networks: it switches on network discovery and file sharing there. A train, cafe or hotel network must be "Public".'
    if ($connected) {
        if ($info.Category -eq 'Public') {
            Add-Row $rows 'OK' 'Network type' 'Windows treats this network as Public (untrusted).' $why
        } elseif ($info.Category -eq 'Private') {
            Add-Row $rows 'RISK' 'Network type' 'Windows treats this network as PRIVATE (trusted): discovery and sharing are open to everyone on it.' $why
        } elseif ($info.Category -eq 'DomainAuthenticated') {
            Add-Row $rows 'INFO' 'Network type' 'Work domain network (managed by your organisation).' $why
        } else {
            Add-Row $rows 'WARNING' 'Network type' 'Could not read the network type.' $why
        }
    }

    # 3 + 4. Firewall
    $why = 'The firewall is what stops other people on the same Wi-Fi from connecting to services on your laptop (file sharing, remote desktop, development servers, vulnerable apps).'
    $third = Get-ThirdPartyFirewall
    $extra = ''
    if ($third) { $extra = (' Note: another firewall product is installed ({0}); it may be in control instead of Windows Firewall.' -f $third) }
    if (-not $info.FwReadable) {
        Add-Row $rows 'WARNING' 'Windows Firewall' ('Could not read the firewall state.' + $extra) $why
    } elseif ($info.FwOff.Count -eq 0) {
        Add-Row $rows 'OK' 'Windows Firewall' ('On for all network types.' + $extra) $why
    } else {
        Add-Row $rows 'RISK' 'Windows Firewall' (('OFF for: {0}.' -f ($info.FwOff -join ', ')) + $extra) $why
    }
    $why = 'With "block all incoming" nothing on the network can start a connection to your laptop, even through apps that were given a firewall exception earlier. Port scans and worm-style attacks hit a closed door.'
    if ($info.Inbound) {
        Add-Row $rows 'OK' 'Incoming connections' 'All incoming connections are blocked on Public networks, including apps with firewall exceptions.' $why
    } else {
        Add-Row $rows 'WARNING' 'Incoming connections' 'Apps with firewall exceptions can still be reached by other devices on this network.' $why
    }

    # 5. Leaky protocols
    $why = 'Windows shouts name lookups (LLMNR, NetBIOS, mDNS) at everyone on the network. An attacker answers them, pretends to be a file server or proxy, and Windows hands over your password hash over SMB. Blocking these outbound on public Wi-Fi removes the whole attack. DHCPv6 is blocked because a rogue IPv6 server can take over DNS.'
    if ($info.LeakHave -ge $info.LeakWant) {
        Add-Row $rows 'OK' 'Leaky LAN protocols' 'SMB, NetBIOS, LLMNR, mDNS, SSDP/WSD and DHCPv6 are blocked from leaving on public Wi-Fi.' $why
    } elseif ($info.LeakHave -gt 0) {
        Add-Row $rows 'WARNING' 'Leaky LAN protocols' ('Only {0} of {1} block rules are active.' -f $info.LeakHave, $info.LeakWant) $why
    } else {
        Add-Row $rows 'WARNING' 'Leaky LAN protocols' 'Not blocked: name lookups and file-sharing logins can leak to other devices on this network.' $why
    }

    # 6. WPAD
    $why = 'With "automatically detect settings" on, Windows asks the local network for a proxy configuration (WPAD). On hostile Wi-Fi the attacker answers and routes your web traffic through their machine.'
    if ((-not $info.WpadUserOn) -and $info.DisableWpad) {
        Add-Row $rows 'OK' 'Proxy auto-discovery (WPAD)' 'Off for your account and for Windows services.' $why
    } else {
        $bits = @()
        if ($info.WpadUserOn) { $bits += 'on for your account' }
        if (-not $info.DisableWpad) { $bits += 'on for Windows services' }
        Add-Row $rows 'WARNING' 'Proxy auto-discovery (WPAD)' ('Windows will accept proxy settings offered by this network ({0}).' -f ($bits -join ', ')) $why
    }

    # 7. Proxy in use
    $why = 'A proxy or setup script you did not set yourself means your web traffic is being routed through someone else.'
    $px = Get-ProxyState
    if ($px.Text -eq 'none') {
        Add-Row $rows 'OK' 'Proxy settings' 'No proxy and no setup script configured.' $why
    } else {
        Add-Row $rows 'WARNING' 'Proxy settings' ('A proxy is configured: {0}. Remove it in Settings > Network > Proxy unless you set it up yourself.' -f $px.Text) $why
    }

    # 8. Auto-join
    $why = 'Your laptop keeps calling out for open networks it has joined before. An attacker only has to broadcast one of those names and Windows connects on its own, without asking.'
    $openAuto = @($profiles | Where-Object { (Test-OpenProfile $_) -and ([string]$_.Mode -eq 'auto') } | ForEach-Object { [string]$_.Name })
    if ($profiles.Count -eq 0) {
        Add-Row $rows 'INFO' 'Auto-join of open networks' 'No saved Wi-Fi networks could be read.' $why
    } elseif ($openAuto.Count -eq 0) {
        Add-Row $rows 'OK' 'Auto-join of open networks' ('None of your {0} saved networks is an open network set to connect automatically.' -f $profiles.Count) $why
    } else {
        $show = @($openAuto | Select-Object -First 6) -join ', '
        Add-Row $rows 'WARNING' 'Auto-join of open networks' ('{0} open network(s) will be joined automatically: {1}' -f $openAuto.Count, $show) $why
    }

    # 9. DNS
    $why = 'DNS turns site names into addresses. On public Wi-Fi it is sent unencrypted to a server chosen by the network, so anyone can see which sites you look up and an attacker can answer with fake addresses.'
    if ($connected) {
        $dnsText = [string]$net.Dns
        if (-not $dnsText) { $dnsText = '(none)' }
        if ($dnsOn) {
            Add-Row $rows 'OK' 'DNS lookups' ('Encrypted DNS is ON (Quad9 over HTTPS, plain DNS blocked on Wi-Fi). Servers: {0}' -f $dnsText) $why
        } elseif ($vpn.FullTunnel) {
            Add-Row $rows 'INFO' 'DNS lookups' ('Handled by your VPN. Wi-Fi adapter servers: {0}' -f $dnsText) $why
        } else {
            if (Test-DohSupported) {
                Add-Row $rows 'WARNING' 'DNS lookups' ('Unencrypted, using servers handed out by this network: {0}. Use the SECURE DNS button once you are past any Wi-Fi login page.' -f $dnsText) $why
            } else {
                Add-Row $rows 'INFO' 'DNS lookups' ('Unencrypted, using servers handed out by this network: {0}. This version of Windows cannot encrypt DNS system-wide (needs Windows 11), so rely on HTTPS-only browsers or a VPN.' -f $dnsText) $why
            }
        }
    }

    # 10. VPN
    $why = 'This is the one thing WiFi Shield cannot do for you: only a VPN (or your phone hotspot) encrypts everything between your laptop and the internet, so the Wi-Fi owner and people nearby see nothing but scrambled data.'
    if ($vpn.FullTunnel) {
        Add-Row $rows 'OK' 'VPN' ('A VPN is carrying your traffic ({0}).' -f ($vpn.Names -join ', ')) $why
    } elseif ($vpn.Present.Count -gt 0) {
        Add-Row $rows 'WARNING' 'VPN' ('VPN software is present ({0}) but it is not carrying all your traffic.' -f ($vpn.Present -join ', ')) $why
    } else {
        Add-Row $rows 'WARNING' 'VPN' 'No VPN active. Sites using HTTPS are still encrypted, but the network can see which sites you visit and anything sent over plain HTTP.' $why
    }

    # 11. Router identity
    $why = 'ARP spoofing: an attacker tells your laptop "I am the router" so all your traffic flows through their machine. The sign is the router hardware address changing, or two addresses claiming the same hardware address.'
    if ($connected) {
        if (-not $net.Gateway) {
            Add-Row $rows 'INFO' 'Router identity (ARP)' 'No router found on this adapter yet.' $why
        } elseif (-not $net.GatewayMac) {
            Add-Row $rows 'INFO' 'Router identity (ARP)' ('Router {0}: hardware address not learned yet. Re-scan in a moment.' -f $net.Gateway) $why
        } elseif (@($net.SharedMacIps).Count -gt 0) {
            $lst = @($net.SharedMacIps | Select-Object -First 4) -join ', '
            Add-Row $rows 'WARNING' 'Router identity (ARP)' ('Router {0} is at {1}, and {2} other address(es) claim the same hardware address ({3}). Some hotspots do this on purpose; it is also what ARP spoofing looks like.' -f $net.Gateway, $net.GatewayMac, @($net.SharedMacIps).Count, $lst) $why
        } else {
            Add-Row $rows 'OK' 'Router identity (ARP)' ('Router {0} is at {1}; nothing else claims that address. The live monitor watches for changes.' -f $net.Gateway, $net.GatewayMac) $why
        }
    }

    # 12. Routes pushed by the network
    $why = 'A hostile network can push extra routes to your laptop (DHCP option 121, the "TunnelVision" trick) that pull traffic out of a VPN tunnel and send it through the attacker instead.'
    if ($connected) {
        $broad = @($net.Routes | Where-Object { $_ -notmatch '/32 via' })
        if (@($net.Routes).Count -eq 0) {
            Add-Row $rows 'OK' 'Routes from the network' 'The network has not pushed any extra routes.' $why
        } elseif ($broad.Count -eq 0) {
            Add-Row $rows 'INFO' 'Routes from the network' ('Single-host routes only (normal when a VPN is connected): {0}' -f (@($net.Routes | Select-Object -First 3) -join '; ')) $why
        } else {
            Add-Row $rows 'WARNING' 'Routes from the network' ('Extra routes are present on this adapter: {0}. If you use a VPN these can pull traffic outside it.' -f (@($broad | Select-Object -First 4) -join '; ')) $why
        }
    }

    # 13. Is something sitting in the path?
    $why = 'A captive portal or an attacker in the middle can rewrite web pages and present fake certificates. Never type account passwords into, or run commands suggested by, a Wi-Fi login page.'
    if ($connected -and (-not $SkipInternet)) {
        $probe = Test-HttpProbe
        $t1 = Test-TlsHost 'www.microsoft.com'
        $t2 = Test-TlsHost 'www.cloudflare.com'
        $okCount = @(@($t1, $t2) | Where-Object { $_ -eq 'ok' }).Count
        $badCount = @(@($t1, $t2) | Where-Object { $_ -eq 'invalid' }).Count
        if ($probe -eq 'open' -and $okCount -eq 2) {
            Add-Row $rows 'OK' 'Internet path check' 'Clean: the test page arrived unmodified and HTTPS certificates are genuine.' $why
        } elseif ($probe -eq 'open' -and $badCount -gt 0) {
            Add-Row $rows 'RISK' 'Internet path check' 'HTTPS certificate check FAILED: something on this network is impersonating secure sites. Do not log in to anything here.' $why
        } elseif ($probe -eq 'portal') {
            Add-Row $rows 'WARNING' 'Internet path check' 'A Wi-Fi login page (captive portal) is intercepting traffic. Sign in to the Wi-Fi, then press Re-scan.' $why
        } elseif ($probe -eq 'none' -and $okCount -eq 0) {
            Add-Row $rows 'WARNING' 'Internet path check' 'No internet access right now.' $why
        } else {
            Add-Row $rows 'INFO' 'Internet path check' ('Partial result: test page = {0}, genuine HTTPS certificates = {1} of 2.' -f $probe, $okCount) $why
        }
    }

    # 14. Remote access and sharing
    $why = 'Remote Desktop, shared folders and the old SMB1 protocol are favourite targets for other machines on the same network.'
    $rem = Get-RemoteInfo
    $bits = @()
    if ($rem.Rdp) { $bits += 'Remote Desktop is enabled' }
    if (@($rem.Shares).Count -gt 0) { $bits += ('shared folders: ' + (@($rem.Shares | Select-Object -First 4) -join ', ')) }
    if ($rem.Smb1) { $bits += 'the outdated SMB1 protocol is enabled' }
    if ($bits.Count -eq 0) {
        Add-Row $rows 'OK' 'Remote access and sharing' 'Remote Desktop is off, no folders are shared, SMB1 is off.' $why
    } elseif ($info.Inbound) {
        Add-Row $rows 'INFO' 'Remote access and sharing' (($bits -join '; ') + '. Unreachable from this network while incoming connections are blocked.') $why
    } else {
        Add-Row $rows 'WARNING' 'Remote access and sharing' (($bits -join '; ') + '.') $why
    }

    # 15. Antivirus
    $why = 'Hostile Wi-Fi login pages now try to trick people into running commands or installing a "fix". Real-time antivirus is the last line of defence if something gets through.'
    $av = Get-AvInfo
    if (@($av.Active).Count -gt 0) {
        Add-Row $rows 'OK' 'Antivirus' ('Real-time protection is on ({0}).' -f (@($av.Active) -join ', ')) $why
    } elseif ($av.Known) {
        Add-Row $rows 'RISK' 'Antivirus' 'No antivirus reports real-time protection as switched on.' $why
    } else {
        Add-Row $rows 'INFO' 'Antivirus' 'Could not read the antivirus status.' $why
    }

    return @{ Rows = $rows.ToArray(); Info = $info; Net = $net; Vpn = $vpn; DnsOn = $dnsOn }
}

# ----------------------------------------------------------------------------
# Shield ON / OFF
# ----------------------------------------------------------------------------
function Add-Result {
    param($List, [string]$Step, [bool]$Ok, [string]$Msg)
    [void]$List.Add(@{ Step = $Step; Ok = $Ok; Msg = $Msg })
}

function Enable-Shield {
    param([switch]$DryRun)
    $out = New-Object System.Collections.ArrayList
    $state = Get-State
    $ctx = Get-Context
    $profiles = @(Get-WlanProfiles)

    # ---- Phase A: write down the current settings first (read-only) ----
    if ($null -eq $state.Firewall) {
        try {
            $bk = @{}
            foreach ($p in @(Get-NetFirewallProfile -ErrorAction Stop)) {
                $bk[[string]$p.Name] = @{ Enabled = [string]$p.Enabled; DefaultInboundAction = [string]$p.DefaultInboundAction; AllowInboundRules = [string]$p.AllowInboundRules }
            }
            if ($bk.Count -gt 0) { $state.Firewall = $bk }
        } catch { Add-Err 'Enable-Shield.firewallBackup' $_ }
    }
    $uk = Get-UserInetKey
    if ($null -eq $state.Wpad) {
        $state.Wpad = @{ UserKey = $uk; AutoDetect = (Get-RegValue $uk 'AutoDetect'); BlobAutoDetect = (Get-WpadBlobBit $uk); DisableWpad = (Get-RegValue $script:WinHttpKey 'DisableWpad') }
    }
    $cat = ''
    $catName = ''
    if ($ctx.Profile) {
        $cat = [string]$ctx.Profile.NetworkCategory
        $catName = [string]$ctx.Profile.Name
    }
    if ($cat -eq 'Private') {
        $known = @(@($state.Categories) | Where-Object { [string]$_.Name -eq $catName })
        if ($known.Count -eq 0) { $state.Categories = @($state.Categories) + @(@{ Name = $catName; Previous = $cat }) }
    }
    $targets = @($profiles | Where-Object { (Test-OpenProfile $_) -and ([string]$_.Mode -eq 'auto') } | ForEach-Object { [string]$_.Name })

    if ($DryRun) {
        Add-Result $out 'Plan' $true ('firewall backup captured: {0}; network type now: {1}; open auto-join networks to switch to manual: {2}; proxy auto-detect value: {3}; blob bit: {4}; DisableWpad: {5}' -f [bool]$state.Firewall, $cat, $targets.Count, [string]$state.Wpad.AutoDetect, [string]$state.Wpad.BlobAutoDetect, [string]$state.Wpad.DisableWpad)
        return $out.ToArray()
    }

    $state.ShieldOn = $true
    $state.AppliedAt = (Get-Date).ToString('s')
    try {
        Save-State $state
    } catch {
        Add-Result $out 'Backup' $false ('Could not save a backup of your current settings, so nothing was changed: ' + $_.Exception.Message)
        return $out.ToArray()
    }

    # ---- Phase B: apply ----
    try {
        Set-NetFirewallProfile -Name @('Domain', 'Private', 'Public') -Enabled True -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
        Set-NetFirewallProfile -Name 'Public' -DefaultInboundAction Block -AllowInboundRules False -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
        Add-Result $out 'Firewall' $true 'Firewall on; all incoming connections blocked on Public networks.'
    } catch { Add-Result $out 'Firewall' $false ('Could not change the firewall: ' + $_.Exception.Message) }

    try {
        if (-not $ctx.IfIndex) {
            Add-Result $out 'Network type' $true 'Not connected; Windows already treats new networks as Public.'
        } elseif ($cat -eq 'Public') {
            Add-Result $out 'Network type' $true 'Already Public.'
        } elseif ($cat -eq 'DomainAuthenticated') {
            Add-Result $out 'Network type' $true 'Work domain network; left alone.'
        } else {
            Set-NetConnectionProfile -InterfaceIndex $ctx.IfIndex -NetworkCategory Public -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
            Add-Result $out 'Network type' $true ("'{0}' switched from {1} to Public." -f $catName, $cat)
        }
    } catch { Add-Result $out 'Network type' $false ('Could not set the network to Public: ' + $_.Exception.Message) }

    try {
        Get-NetFirewallRule -Name ($script:RulePrefix + 'Out-*') -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue -WhatIf:$script:Dry | Out-Null
        foreach ($d in $script:LeakRules) {
            New-NetFirewallRule -Name $d.Name -DisplayName $d.Display -Group $script:RuleGroup -Direction Outbound -Action Block -Protocol $d.Protocol -RemotePort $d.Ports -Profile Public -InterfaceType Wireless -Enabled True -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
        }
        Add-Result $out 'Leaky protocols' $true 'SMB, NetBIOS, LLMNR, mDNS, SSDP/WSD and DHCPv6 blocked outbound on public Wi-Fi.'
    } catch { Add-Result $out 'Leaky protocols' $false ('Could not create the block rules: ' + $_.Exception.Message) }

    try {
        Set-RegDword $uk 'AutoDetect' 0
        Set-WpadBlobBit $uk $false
        Set-RegDword $script:WinHttpKey 'DisableWpad' 1
        Add-Result $out 'Proxy auto-discovery' $true 'WPAD switched off.'
    } catch { Add-Result $out 'Proxy auto-discovery' $false ('Could not switch off WPAD: ' + $_.Exception.Message) }

    try {
        $changed = @()
        $failed = @()
        foreach ($t in $targets) {
            if ($t.Contains('"')) { $failed += $t; continue }
            if ($script:Dry) { $changed += $t; continue }
            $r = Invoke-Native -File $script:Netsh -Arguments ('wlan set profileparameter name="{0}" connectionmode=manual' -f $t)
            if ($r.ExitCode -eq 0) { $changed += $t } else { $failed += $t }
        }
        if ($changed.Count -gt 0) {
            $state.AutoConnect = @(@($state.AutoConnect) + $changed | Select-Object -Unique)
            Save-State $state
        }
        if ($failed.Count -gt 0) {
            Add-Result $out 'Auto-join' $false ('Could not change: ' + ($failed -join ', '))
        } elseif ($changed.Count -gt 0) {
            Add-Result $out 'Auto-join' $true ('{0} open network(s) will no longer be joined automatically: {1}' -f $changed.Count, ($changed -join ', '))
        } else {
            Add-Result $out 'Auto-join' $true 'No open networks were set to join automatically.'
        }
    } catch { Add-Result $out 'Auto-join' $false ('Could not update saved networks: ' + $_.Exception.Message) }

    return $out.ToArray()
}

# Sets a saved (not currently connected) network back to Private in Windows' network list.
# Returns 'changed', 'nothing' (not found or already not Public) or 'failed'.
function Set-SavedNetworkPrivate {
    param([string]$Name)
    if ($script:Dry) { return 'nothing' }
    $res = 'nothing'
    try {
        $base = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\NetworkList\Profiles'
        foreach ($k in @(Get-ChildItem -LiteralPath $base -ErrorAction Stop)) {
            $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
            if ($p -and ([string]$p.ProfileName -eq $Name) -and ($null -ne $p.Category) -and ([int]$p.Category -eq 0)) {
                Set-ItemProperty -LiteralPath $k.PSPath -Name 'Category' -Value 1 -Type DWord -ErrorAction Stop
                $res = 'changed'
            }
        }
    } catch {
        Add-Err 'Set-SavedNetworkPrivate' $_
        $res = 'failed'
    }
    return $res
}

# A network that could not be set back at DISENGAGE is put right the next time it is the connected one.
function Restore-PendingCategory {
    param($Ctx, $State)
    try {
        if ($script:Dry -or (-not $State) -or $State.ShieldOn) { return }
        $pend = @(@($State.Categories) | Where-Object { $_ })
        if (($pend.Count -eq 0) -or (-not $Ctx) -or (-not $Ctx.Profile) -or (-not (Test-IsAdmin))) { return }
        $cur = [string]$Ctx.Profile.Name
        $hit = @($pend | Where-Object { [string]$_.Name -eq $cur }) | Select-Object -First 1
        if (-not $hit) { return }
        if (([string]$Ctx.Profile.NetworkCategory -eq 'Public') -and ([string]$hit.Previous -eq 'Private')) {
            Set-NetConnectionProfile -InterfaceIndex $Ctx.IfIndex -NetworkCategory Private -ErrorAction Stop | Out-Null
            Write-Log ("'{0}' set back to Private, as it was before the Shield was switched on." -f $cur)
        }
        $State.Categories = @($pend | Where-Object { [string]$_.Name -ne $cur })
        Save-State $State
    } catch { Add-Err 'Restore-PendingCategory' $_ }
}

function Disable-Shield {
    $out = New-Object System.Collections.ArrayList
    $state = Get-State
    if ($state.Dns -and $state.Dns.Active) {
        $r = Disable-SecureDns
        Add-Result $out 'Encrypted DNS' ([bool]$r.Ok) ([string]$r.Msg)
        $state = Get-State
    }

    try {
        Get-NetFirewallRule -Name ($script:RulePrefix + '*') -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue -WhatIf:$script:Dry | Out-Null
        Add-Result $out 'Leaky protocols' $true 'Block rules removed.'
    } catch { Add-Result $out 'Leaky protocols' $false ('Could not remove the block rules: ' + $_.Exception.Message) }

    if ($state.Firewall) {
        try {
            $wasOff = @()
            foreach ($n in @('Domain', 'Private', 'Public')) {
                $b = $state.Firewall[$n]
                if (-not $b) { continue }
                $inAct = [string]$b.DefaultInboundAction
                $inRules = [string]$b.AllowInboundRules
                try {
                    Set-NetFirewallProfile -Name $n -DefaultInboundAction $inAct -AllowInboundRules $inRules -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
                } catch {
                    # Some systems refuse "NotConfigured" for local policy: use the Windows defaults it stands for.
                    if ($inAct -ne 'Allow' -and $inAct -ne 'Block') { $inAct = 'Block' }
                    if ($inRules -ne 'True' -and $inRules -ne 'False') { $inRules = 'True' }
                    Set-NetFirewallProfile -Name $n -DefaultInboundAction $inAct -AllowInboundRules $inRules -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
                }
                if ([string]$b.Enabled -eq 'False') { $wasOff += $n }
            }
            $msg = 'Incoming-connection settings are back to what they were.'
            if ($wasOff.Count -gt 0) { $msg += (' The firewall was switched off for {0} before; it has been left ON.' -f ($wasOff -join ', ')) }
            Add-Result $out 'Firewall' $true $msg
        } catch { Add-Result $out 'Firewall' $false ('Could not restore the firewall settings: ' + $_.Exception.Message) }
    }

    if ($state.Wpad) {
        try {
            $uk = [string]$state.Wpad.UserKey
            if ((-not $uk) -or ($uk -notmatch '(?i)\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings$')) { $uk = Get-UserInetKey }
            if ($null -eq $state.Wpad.AutoDetect) { Remove-RegValue $uk 'AutoDetect' } else { Set-RegDword $uk 'AutoDetect' ([int]$state.Wpad.AutoDetect) }
            if ($state.Wpad.BlobAutoDetect -eq $true) { Set-WpadBlobBit $uk $true }
            if ($null -eq $state.Wpad.DisableWpad) { Remove-RegValue $script:WinHttpKey 'DisableWpad' } else { Set-RegDword $script:WinHttpKey 'DisableWpad' ([int]$state.Wpad.DisableWpad) }
            Add-Result $out 'Proxy auto-discovery' $true 'Back to the previous setting.'
        } catch { Add-Result $out 'Proxy auto-discovery' $false ('Could not restore WPAD settings: ' + $_.Exception.Message) }
    }

    $names = @(@($state.AutoConnect) | Where-Object { $_ })
    if ($names.Count -gt 0) {
        $bad = @()
        foreach ($t in $names) {
            if ($script:Dry) { continue }
            if (([string]$t).Contains('"')) { continue }
            $r = Invoke-Native -File $script:Netsh -Arguments ('wlan set profileparameter name="{0}" connectionmode=auto' -f [string]$t)
            if ($r.ExitCode -ne 0) { $bad += [string]$t }
        }
        if ($bad.Count -gt 0) {
            Add-Result $out 'Auto-join' $false ('Could not switch back (network may have been forgotten): ' + ($bad -join ', '))
        } else {
            Add-Result $out 'Auto-join' $true ('{0} network(s) set back to join automatically.' -f $names.Count)
        }
    }

    $doneName = ''
    try {
        $ctx = Get-Context
        if ($ctx.Profile) {
            $cur = [string]$ctx.Profile.Name
            $hit = @(@($state.Categories) | Where-Object { [string]$_.Name -eq $cur }) | Select-Object -First 1
            if ($hit -and ([string]$ctx.Profile.NetworkCategory -eq 'Public') -and ([string]$hit.Previous -eq 'Private')) {
                Set-NetConnectionProfile -InterfaceIndex $ctx.IfIndex -NetworkCategory Private -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
                Add-Result $out 'Network type' $true ("'{0}' set back to Private, as it was." -f $cur)
            }
            if ($hit) { $doneName = $cur }
        }
    } catch { Add-Result $out 'Network type' $false ('Could not restore the network type: ' + $_.Exception.Message) }

    # Networks the Shield switched to Public that are not connected right now: put the saved value back in Windows' own list.
    $pendingCats = @()
    $backNames = @()
    foreach ($c in @(@($state.Categories) | Where-Object { $_ })) {
        $nm = [string]$c.Name
        if ((-not $nm) -or ($nm -eq $doneName) -or ([string]$c.Previous -ne 'Private')) { continue }
        $r = Set-SavedNetworkPrivate $nm
        if ($r -eq 'changed') { $backNames += $nm } elseif ($r -eq 'failed') { $pendingCats += $c }
    }
    if ($backNames.Count -gt 0) { Add-Result $out 'Other networks' $true ('Set back to Private, as before: ' + ($backNames -join ', ')) }
    if ($pendingCats.Count -gt 0) { Add-Result $out 'Other networks' $false ('Could not set back to Private yet (it will be retried when you connect): ' + (@($pendingCats | ForEach-Object { [string]$_.Name }) -join ', ')) }

    try {
        # keep any Password Guard backup that could not be restored, so it can be retried
        $fresh = New-State
        $left = Get-State
        if ($left.Guard) { $fresh.Guard = $left.Guard }
        if ($pendingCats.Count -gt 0) { $fresh.Categories = @($pendingCats) }
        Save-State $fresh
    } catch { Add-Result $out 'Backup' $false ('Could not clear the saved backup: ' + $_.Exception.Message) }
    return $out.ToArray()
}

# ----------------------------------------------------------------------------
# Encrypted DNS (Windows 11)
# ----------------------------------------------------------------------------
function Test-DohSupported {
    return ((Test-Cmd 'Get-DnsClientDohServerAddress') -and (Test-Cmd 'Set-DnsClientDohServerAddress') -and (Test-Cmd 'Add-DnsClientDohServerAddress'))
}

function Get-DohIfBase {
    param([string]$IfGuid)
    return ('SYSTEM\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters\' + $IfGuid + '\DohInterfaceSettings')
}

function Get-DohIfPath {
    param([string]$IfGuid, $Server)
    $leaf = 'Doh'
    if ($Server.V6) { $leaf = 'Doh6' }
    return ((Get-DohIfBase $IfGuid) + '\' + $leaf + '\' + [string]$Server.Ip)
}

function Enable-SecureDns {
    $res = @{ Ok = $false; Msg = '' }
    if (-not (Test-DohSupported)) {
        $res.Msg = 'This version of Windows has no built-in encrypted DNS (it needs Windows 11). In Chrome or Edge you can turn on Settings > Privacy and security > Use secure DNS instead.'
        return $res
    }
    $ctx = Get-Context
    if (-not $ctx.IfIndex -or -not $ctx.IsWifi) {
        $res.Msg = 'Encrypted DNS is applied to a Wi-Fi connection. Connect to Wi-Fi first.'
        return $res
    }
    if ((Test-HttpProbe) -ne 'open') {
        $res.Msg = 'The Wi-Fi is not giving full internet access yet (a login page is probably waiting). Sign in to the Wi-Fi first, then switch encrypted DNS on.'
        return $res
    }

    $state = Get-State
    if (-not ($state.Dns -and $state.Dns.Active)) {
        $dns = @{ Active = $true; IfGuid = $ctx.IfGuid; IfAlias = $ctx.IfAlias; PrevV4 = ''; PrevV6 = ''; Doh = @(); IfKeyExisted = $false; IfKeys = @() }
        $dns.PrevV4 = [string](Get-RegValue ('HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\' + $ctx.IfGuid) 'NameServer')
        $dns.PrevV6 = [string](Get-RegValue ('HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\' + $ctx.IfGuid) 'NameServer')
        $doh = @()
        foreach ($sv in $script:DohServers) {
            $ex = $null
            try { $ex = Get-DnsClientDohServerAddress -ServerAddress $sv.Ip -ErrorAction Stop | Select-Object -First 1 } catch { $ex = $null }
            if ($ex) { $doh += @{ Ip = $sv.Ip; Existed = $true; AutoUpgrade = [bool]$ex.AutoUpgrade; AllowFallbackToUdp = [bool]$ex.AllowFallbackToUdp } }
            else { $doh += @{ Ip = $sv.Ip; Existed = $false; AutoUpgrade = $false; AllowFallbackToUdp = $false } }
        }
        $dns.Doh = $doh
        $keys = @()
        $k = $null
        try {
            $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey((Get-DohIfBase $ctx.IfGuid))
            $dns.IfKeyExisted = ($null -ne $k)
        } catch { Add-Err 'Enable-SecureDns.ifKey' $_ } finally { if ($k) { $k.Close() } }
        foreach ($sv in $script:DohServers) {
            $path = Get-DohIfPath $ctx.IfGuid $sv
            $entry = @{ Path = $path; Existed = $false; Flags = $null }
            $k2 = $null
            try {
                $k2 = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($path)
                if ($null -ne $k2) {
                    $entry.Existed = $true
                    $entry.Flags = $k2.GetValue('DohFlags', $null)
                }
            } catch { Add-Err 'Enable-SecureDns.ifKeyRead' $_ } finally { if ($k2) { $k2.Close() } }
            $keys += $entry
        }
        $dns.IfKeys = $keys
        $state.Dns = $dns
        try {
            Save-State $state
        } catch {
            $res.Msg = 'Could not save a backup of your DNS settings, so nothing was changed: ' + $_.Exception.Message
            return $res
        }
    }

    try {
        foreach ($sv in $script:DohServers) {
            $ex = $null
            try { $ex = Get-DnsClientDohServerAddress -ServerAddress $sv.Ip -ErrorAction Stop | Select-Object -First 1 } catch { $ex = $null }
            if ($ex) {
                Set-DnsClientDohServerAddress -ServerAddress $sv.Ip -AutoUpgrade $true -AllowFallbackToUdp $false -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
            } else {
                Add-DnsClientDohServerAddress -ServerAddress $sv.Ip -DohTemplate $script:DohTemplate -AutoUpgrade $true -AllowFallbackToUdp $false -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
            }
        }
        foreach ($sv in $script:DohServers) {
            if ($script:Dry) { continue }
            $k3 = $null
            try {
                $k3 = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey((Get-DohIfPath $ctx.IfGuid $sv))
                $k3.SetValue('DohFlags', [long]1, [Microsoft.Win32.RegistryValueKind]::QWord)
            } catch { Add-Err 'Enable-SecureDns.flags' $_ } finally { if ($k3) { $k3.Close() } }
        }
        Get-NetFirewallRule -Name ($script:RulePrefix + 'Dns-*') -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue -WhatIf:$script:Dry | Out-Null
        foreach ($d in $script:DnsRules) {
            New-NetFirewallRule -Name $d.Name -DisplayName $d.Display -Group $script:RuleGroup -Direction Outbound -Action Block -Protocol $d.Protocol -RemotePort 53 -Profile Any -InterfaceType Wireless -Enabled True -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
        }
        $addrs = @($script:DohServers | ForEach-Object { [string]$_.Ip })
        try {
            Set-DnsClientServerAddress -InterfaceIndex $ctx.IfIndex -ServerAddresses $addrs -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
        } catch {
            # IPv6 may be switched off on this adapter: IPv4 servers alone are enough then.
            Add-Err 'Enable-SecureDns.setBoth' $_
            $addrs4 = @($script:DohServers | Where-Object { -not $_.V6 } | ForEach-Object { [string]$_.Ip })
            Set-DnsClientServerAddress -InterfaceIndex $ctx.IfIndex -ServerAddresses $addrs4 -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
        }
    } catch {
        $why = [string]$_.Exception.Message
        [void](Disable-SecureDns)
        $res.Msg = 'Could not switch encrypted DNS on, so your DNS settings were put back: ' + $why
        return $res
    }

    # Prove it works. Plain DNS cannot leave through Wi-Fi now, so a successful lookup is an encrypted one.
    $good = $false
    for ($n = 0; ($n -lt 4) -and (-not $good); $n++) {
        try { if (-not $script:Dry) { Clear-DnsClientCache -ErrorAction SilentlyContinue | Out-Null } } catch { }
        try {
            $ans = @(Resolve-DnsName -Name 'www.microsoft.com' -Type A -DnsOnly -ErrorAction Stop)
            if ($ans.Count -gt 0) { $good = $true }
        } catch { Start-Sleep -Milliseconds 1500 }
    }
    if (-not $good) {
        [void](Disable-SecureDns)
        $res.Msg = 'Encrypted DNS did not work on this network (it may block it), so your DNS settings were put back to how they were.'
        return $res
    }
    $res.Ok = $true
    $res.Msg = 'Encrypted DNS is on: lookups go to Quad9 over HTTPS and plain DNS is blocked on Wi-Fi.'
    return $res
}

function Disable-SecureDns {
    $res = @{ Ok = $true; Msg = 'Encrypted DNS is off; DNS settings are back to how they were.' }
    try { Get-NetFirewallRule -Name ($script:RulePrefix + 'Dns-*') -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue -WhatIf:$script:Dry | Out-Null } catch { Add-Err 'Disable-SecureDns.rules' $_ }
    $state = Get-State
    $dns = $state.Dns
    if (-not $dns) { return $res }

    $ifIndex = $null
    try {
        $a = Get-NetAdapter -ErrorAction Stop | Where-Object { [string]$_.InterfaceGuid -eq [string]$dns.IfGuid } | Select-Object -First 1
        if ($a) { $ifIndex = [int]$a.InterfaceIndex }
    } catch { Add-Err 'Disable-SecureDns.adapter' $_ }
    if ($ifIndex) {
        try {
            Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
            $prev = @((([string]$dns.PrevV4) + ' ' + ([string]$dns.PrevV6)) -split '[,\s]+' | Where-Object { $_ })
            if ($prev.Count -gt 0) { Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses $prev -ErrorAction Stop -WhatIf:$script:Dry | Out-Null }
        } catch {
            $res.Ok = $false
            $res.Msg = 'Could not put the DNS servers back automatically: ' + $_.Exception.Message + ' Fix: Settings > Network & internet > Wi-Fi > Hardware properties > DNS server assignment > Automatic.'
        }
    } else {
        $res.Ok = $false
        $res.Msg = 'The Wi-Fi adapter was not found, so its DNS servers were not reset. Fix: Settings > Network & internet > Wi-Fi > Hardware properties > DNS server assignment > Automatic.'
    }

    foreach ($e in @($dns.Doh)) {
        if (-not $e) { continue }
        try {
            if ($e.Existed) {
                Set-DnsClientDohServerAddress -ServerAddress ([string]$e.Ip) -AutoUpgrade ([bool]$e.AutoUpgrade) -AllowFallbackToUdp ([bool]$e.AllowFallbackToUdp) -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
            } else {
                Remove-DnsClientDohServerAddress -ServerAddress ([string]$e.Ip) -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
            }
        } catch { Add-Err 'Disable-SecureDns.doh' $_ }
    }

    try {
        if ($script:Dry) {
            # self-test: registry untouched
        } elseif ([string]$dns.IfGuid -notmatch '^\{[0-9A-Fa-f\-]{36}\}$') {
            Add-Err 'Disable-SecureDns.ifKeys' 'the saved adapter id is not valid, so no registry keys were touched'
        } elseif (-not $dns.IfKeyExisted) {
            [Microsoft.Win32.Registry]::LocalMachine.DeleteSubKeyTree((Get-DohIfBase ([string]$dns.IfGuid)), $false)
        } else {
            $dohBase = [string](Get-DohIfBase ([string]$dns.IfGuid))
            foreach ($e in @($dns.IfKeys)) {
                if (-not $e) { continue }
                if (-not ([string]$e.Path).StartsWith($dohBase, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                if ($e.Existed) {
                    if ($null -ne $e.Flags) {
                        $k = $null
                        try {
                            $k = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey([string]$e.Path)
                            $k.SetValue('DohFlags', [long]$e.Flags, [Microsoft.Win32.RegistryValueKind]::QWord)
                        } finally { if ($k) { $k.Close() } }
                    }
                } else {
                    [Microsoft.Win32.Registry]::LocalMachine.DeleteSubKeyTree([string]$e.Path, $false)
                }
            }
        }
    } catch { Add-Err 'Disable-SecureDns.ifKeys' $_ }

    try { if (-not $script:Dry) { Clear-DnsClientCache -ErrorAction SilentlyContinue | Out-Null } } catch { }
    if ($res.Ok) {
        $state.Dns = $null
        try { Save-State $state } catch { Add-Err 'Disable-SecureDns.save' $_ }
    }
    return $res
}

# ----------------------------------------------------------------------------
# Headless entry points for the installer / uninstaller
# ----------------------------------------------------------------------------
# Closes any other running copy of the app (this process is never touched).
function Stop-OtherInstances {
    $n = 0
    try {
        foreach ($p in @(Get-CimInstance -ClassName Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop)) {
            $cl = [string]$p.CommandLine
            if ([int]$p.ProcessId -eq $PID) { continue }
            if ($cl -notmatch '(?i)NicellShield\.ps1|WiFiShield\.ps1') { continue }
            if ($cl -match '(?i)\s-(Restore|Stop|SelfTest)\b') { continue }
            try { Stop-Process -Id ([int]$p.ProcessId) -Force -ErrorAction Stop; $n++ } catch { Add-Err 'Stop-OtherInstances.kill' $_ }
        }
    } catch { Add-Err 'Stop-OtherInstances' $_ }
    return $n
}

# Switches every protection off and restores all saved settings, with no window. Returns a process exit code.
function Invoke-Restore {
    if (-not (Test-IsAdmin)) {
        Write-Output 'Restore needs administrator rights. Nothing was changed.'
        return 2
    }
    if ([System.Environment]::Is64BitOperatingSystem -and (-not [System.Environment]::Is64BitProcess)) {
        # 32-bit PowerShell sees a different registry view: hand over to the 64-bit one.
        $native = Join-Path $env:SystemRoot 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
        if (Test-Path -LiteralPath $native) {
            $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $script:ScriptPath), '-Restore')
            $proc = Start-Process -FilePath $native -ArgumentList $argList -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
            Write-Output ('Restore ran in 64-bit PowerShell (exit code {0}).' -f $proc.ExitCode)
            return [int]$proc.ExitCode
        }
        Write-Output 'Restore needs 64-bit PowerShell, which was not found. Nothing was changed.'
        return 3
    }
    Initialize-Log
    $closed = Stop-OtherInstances
    if ($closed -gt 0) { Write-Output ('Closed {0} running copy(ies) of Nicell Shield.' -f $closed) }
    $bad = 0
    $res = @()
    try {
        $res = @(Disable-Guards) + @(Disable-Shield)
    } catch {
        Write-Output ('Restore stopped with an error: ' + $_.Exception.Message)
        try { Write-Log ('Restore failed: ' + $_.Exception.Message) 'ERROR' } catch { }
        return 1
    }
    foreach ($r in $res) {
        if (-not $r) { continue }
        $tag = 'done'
        if (-not $r.Ok) { $tag = 'FAILED'; $bad++ }
        $line = ('[{0}] {1}: {2}' -f $tag, [string]$r.Step, [string]$r.Msg)
        Write-Output $line
        try { Write-Log ('Restore - ' + $line) } catch { }
    }
    if ($res.Count -eq 0) { Write-Output 'Nothing was switched on, so there was nothing to restore.' }
    if ($bad -gt 0) { return 1 }
    return 0
}
