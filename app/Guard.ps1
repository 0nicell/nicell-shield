# Nicell Shield - Password Guard and Bluetooth guard.
# Closes the ways a stranger on the same network can get at passwords:
#   * logins sent in clear text (FTP, Telnet, POP3, IMAP, SMTP 25, LDAP) are blocked on public Wi-Fi
#   * Windows no longer signs in silently to web servers (stops password-hash theft over HTTP)
#   * browsers are told to insist on HTTPS (defeats SSL stripping)
#   * the WebDAV client is switched off (another silent-logon channel)
#   * Swift Pair pop-ups are off (Bluetooth pairing-prompt spam)

$script:PwRule = @{
    Name    = 'WiFiShield-Pw-ClearAuth'
    Display = 'Nicell Shield - block logins sent in clear text (FTP, Telnet, POP3, IMAP, SMTP 25, LDAP)'
    Ports   = @('21', '23', '25', '110', '143', '389')
}

$script:BrowserPolicies = @(
    @{ Exe = 'chrome.exe';  Name = 'Chrome';  Key = 'HKLM:\SOFTWARE\Policies\Google\Chrome';       Value = 'HttpsOnlyMode'; Data = 'force_balanced_enabled' },
    @{ Exe = 'msedge.exe';  Name = 'Edge';    Key = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';      Value = 'HttpsOnlyMode'; Data = 'force_balanced_enabled' },
    @{ Exe = 'brave.exe';   Name = 'Brave';   Key = 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave'; Value = 'HttpsOnlyMode'; Data = 'force_balanced_enabled' },
    @{ Exe = 'firefox.exe'; Name = 'Firefox'; Key = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox';     Value = 'HttpsOnlyMode'; Data = 'enabled' }
)

$script:GuardNames = [ordered]@{}
$script:GuardNames['ClearAuth']   = 'clear-text logins blocked'
$script:GuardNames['SilentLogon'] = 'silent Windows logon off'
$script:GuardNames['Https']       = 'HTTPS-only browsers'
$script:GuardNames['WebDav']      = 'WebDAV client off'
$script:GuardNames['SwiftPair']   = 'Swift Pair pop-ups off'

# A key inside the hive of the person at the keyboard (same idea as Get-UserInetKey).
function Get-UserKey {
    param([string]$Sub)
    $inet = Get-UserInetKey
    $root = $inet.Substring(0, $inet.Length - $script:InetSub.Length)
    return ($root + $Sub)
}

function Set-RegString {
    param([string]$Path, [string]$Name, [string]$Value)
    if ($script:Dry) { return }
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType String -Force -ErrorAction Stop | Out-Null
}

function Test-BrowserInstalled {
    param([string]$Exe)
    $sub = 'Software\Microsoft\Windows\CurrentVersion\App Paths\' + $Exe
    $p1 = 'HKLM:\' + $sub
    $p2 = Get-UserKey $sub
    return ((Test-Path -LiteralPath $p1) -or (Test-Path -LiteralPath $p2))
}

function Get-WebDavMode {
    try {
        $svc = Get-CimInstance -ClassName Win32_Service -Filter "Name='WebClient'" -ErrorAction Stop
        if ($svc) { return [string]$svc.StartMode }
    } catch { Add-Err 'Get-WebDavMode' $_ }
    return 'absent'
}

function Get-GuardInfo {
    $g = @{ ClearAuth = $false; SilentLogonOff = $false; Browsers = @(); HttpsOk = $true; WebDav = 'absent'; SwiftPairOff = $false }
    try {
        $r = @(Get-NetFirewallRule -Name $script:PwRule.Name -ErrorAction SilentlyContinue | Where-Object { [string]$_.Enabled -eq 'True' -and [string]$_.Action -eq 'Block' })
        $g.ClearAuth = ($r.Count -gt 0)
    } catch { Add-Err 'Get-GuardInfo.rule' $_ }

    $z = Get-RegValue (Get-UserKey ($script:InetSub + '\Zones\1')) '1A00'
    $g.SilentLogonOff = [bool](($null -ne $z) -and (([int]$z -eq 65536) -or ([int]$z -eq 196608)))

    $list = @()
    foreach ($b in $script:BrowserPolicies) {
        if (-not (Test-BrowserInstalled $b.Exe)) { continue }
        $cur = [string](Get-RegValue $b.Key $b.Value)
        $on = [bool]($cur -match 'enabled')
        if (-not $on) { $g.HttpsOk = $false }
        $list += @{ Name = $b.Name; On = $on; Value = $cur }
    }
    $g.Browsers = $list

    $g.WebDav = Get-WebDavMode
    $qp = Get-RegValue (Get-UserKey 'Software\Microsoft\Windows\CurrentVersion\Bluetooth') 'QuickPair'
    $g.SwiftPairOff = [bool](($null -ne $qp) -and ([int]$qp -eq 0))

    $items = [ordered]@{}
    $items['ClearAuth']   = [bool]$g.ClearAuth
    $items['SilentLogon'] = [bool]$g.SilentLogonOff
    $items['Https']       = [bool]$g.HttpsOk
    $items['WebDav']      = [bool](($g.WebDav -eq 'absent') -or ($g.WebDav -eq 'Disabled'))
    $items['SwiftPair']   = [bool]$g.SwiftPairOff
    $g.Items = $items
    $missing = @()
    foreach ($k in @($items.Keys)) { if (-not $items[$k]) { $missing += [string]$script:GuardNames[$k] } }
    $g.Missing = $missing
    $g.All = ($missing.Count -eq 0)
    return $g
}

function Enable-Guards {
    $out = New-Object System.Collections.ArrayList
    $state = Get-State
    $zoneKey = Get-UserKey ($script:InetSub + '\Zones\1')
    $btKey = Get-UserKey 'Software\Microsoft\Windows\CurrentVersion\Bluetooth'

    # ---- write down the current settings first ----
    if ($null -eq $state.Guard) {
        $state.Guard = @{ Zone1A00 = (Get-RegValue $zoneKey '1A00'); QuickPair = (Get-RegValue $btKey 'QuickPair'); WebDav = (Get-WebDavMode); Policies = @() }
    }
    $recorded = @(@($state.Guard.Policies) | Where-Object { $_ })
    $known = @($recorded | ForEach-Object { [string]$_.Key })
    foreach ($b in $script:BrowserPolicies) {
        if (-not (Test-BrowserInstalled $b.Exe)) { continue }
        if ($known -notcontains [string]$b.Key) {
            $recorded += @{ Key = $b.Key; Value = $b.Value; Prev = (Get-RegValue $b.Key $b.Value) }
        }
    }
    $state.Guard.Policies = $recorded
    try {
        Save-State $state
    } catch {
        Add-Result $out 'Password guard' $false ('Could not save a backup of the current settings, so nothing was changed: ' + $_.Exception.Message)
        return $out.ToArray()
    }

    # ---- apply ----
    try {
        Get-NetFirewallRule -Name ($script:RulePrefix + 'Pw-*') -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue -WhatIf:$script:Dry | Out-Null
        New-NetFirewallRule -Name $script:PwRule.Name -DisplayName $script:PwRule.Display -Group $script:RuleGroup -Direction Outbound -Action Block -Protocol TCP -RemotePort $script:PwRule.Ports -Profile Public -InterfaceType Wireless -Enabled True -ErrorAction Stop -WhatIf:$script:Dry | Out-Null
        Add-Result $out 'Clear-text logins' $true 'FTP, Telnet, POP3, IMAP, SMTP 25 and LDAP are blocked on public Wi-Fi (they send passwords unencrypted).'
    } catch { Add-Result $out 'Clear-text logins' $false ('Could not create the block rule: ' + $_.Exception.Message) }

    try {
        Set-RegDword $zoneKey '1A00' 65536
        Add-Result $out 'Silent Windows logon' $true 'Windows will ask before sending your Windows login to any web server.'
    } catch { Add-Result $out 'Silent Windows logon' $false ('Could not change the setting: ' + $_.Exception.Message) }

    try {
        $done = @()
        foreach ($b in $script:BrowserPolicies) {
            if (-not (Test-BrowserInstalled $b.Exe)) { continue }
            Set-RegString $b.Key $b.Value $b.Data
            $done += [string]$b.Name
        }
        if ($done.Count -gt 0) {
            Add-Result $out 'HTTPS-only browsers' $true ('{0} now insist on HTTPS and warn before any plain-HTTP page. They will show "managed by your organisation" - that is this setting.' -f ($done -join ', '))
        } else {
            Add-Result $out 'HTTPS-only browsers' $true 'No supported browser found.'
        }
    } catch { Add-Result $out 'HTTPS-only browsers' $false ('Could not set the browser policy: ' + $_.Exception.Message) }

    try {
        $mode = Get-WebDavMode
        if ($mode -eq 'absent') {
            Add-Result $out 'WebDAV client' $true 'Not installed on this PC.'
        } elseif ($mode -eq 'Disabled') {
            Add-Result $out 'WebDAV client' $true 'Already off.'
        } else {
            Stop-Service -Name 'WebClient' -Force -ErrorAction SilentlyContinue -WhatIf:$script:Dry
            Set-Service -Name 'WebClient' -StartupType Disabled -ErrorAction Stop -WhatIf:$script:Dry
            Add-Result $out 'WebDAV client' $true 'Switched off.'
        }
    } catch { Add-Result $out 'WebDAV client' $false ('Could not switch it off: ' + $_.Exception.Message) }

    try {
        Set-RegDword $btKey 'QuickPair' 0
        Add-Result $out 'Swift Pair pop-ups' $true 'Windows will no longer pop up "pair this device?" for Bluetooth gadgets that happen to be nearby.'
    } catch { Add-Result $out 'Swift Pair pop-ups' $false ('Could not change the setting: ' + $_.Exception.Message) }

    return $out.ToArray()
}

function Disable-Guards {
    $out = New-Object System.Collections.ArrayList
    $state = Get-State
    try {
        Get-NetFirewallRule -Name ($script:RulePrefix + 'Pw-*') -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue -WhatIf:$script:Dry | Out-Null
    } catch { Add-Err 'Disable-Guards.rule' $_ }
    $gk = $state.Guard
    if (-not $gk) { return $out.ToArray() }
    $zoneKey = Get-UserKey ($script:InetSub + '\Zones\1')
    $btKey = Get-UserKey 'Software\Microsoft\Windows\CurrentVersion\Bluetooth'
    try {
        if ($null -eq $gk.Zone1A00) { Remove-RegValue $zoneKey '1A00' } else { Set-RegDword $zoneKey '1A00' ([int]$gk.Zone1A00) }
        if ($null -eq $gk.QuickPair) { Remove-RegValue $btKey 'QuickPair' } else { Set-RegDword $btKey 'QuickPair' ([int]$gk.QuickPair) }
        $okKeys = @($script:BrowserPolicies | ForEach-Object { [string]$_.Key })
        foreach ($p in @($gk.Policies)) {
            if (-not $p) { continue }
            # only the browser policy values this app sets are ever written back
            if (($okKeys -notcontains [string]$p.Key) -or ([string]$p.Value -ne 'HttpsOnlyMode')) { continue }
            if ($null -eq $p.Prev) { Remove-RegValue ([string]$p.Key) ([string]$p.Value) } else { Set-RegString ([string]$p.Key) ([string]$p.Value) ([string]$p.Prev) }
        }
        $mode = [string]$gk.WebDav
        if (($mode -eq 'Manual') -or ($mode -eq 'Auto')) {
            if ((Get-WebDavMode) -ne 'absent') {
                $st = 'Manual'
                if ($mode -eq 'Auto') { $st = 'Automatic' }
                Set-Service -Name 'WebClient' -StartupType $st -ErrorAction Stop -WhatIf:$script:Dry
            }
        }
        Add-Result $out 'Password guard' $true 'Browser, logon, WebDAV and Swift Pair settings are back to what they were.'
        $state.Guard = $null
        Save-State $state
    } catch { Add-Result $out 'Password guard' $false ('Could not restore every setting: ' + $_.Exception.Message) }
    return $out.ToArray()
}
