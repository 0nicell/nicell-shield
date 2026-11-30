<#
  Nicell Shield 2.1  -  public Wi-Fi and Bluetooth defence for Windows 10 / 11
  Built by Nicell (nicell.ie). Free software under the GNU General Public License v3.0 - see LICENSE.txt.

  Start it with "Nicell Shield.exe" (or "Nicell Shield.cmd"); it asks for administrator rights.
  "Nicell Shield Self-test.exe" (or "Self-test.cmd") writes a read-only diagnostic report.

  Switches:  -SelfTest    read-only diagnostic run          -ShowReport  open the report afterwards
             -Restore     switch every protection off and put all settings back (used by the uninstaller)
             -Stop        close a running copy (used by the installer when upgrading)

  app\Engine.ps1    helpers, saved state, network scan, shield on/off, encrypted DNS
  app\Guard.ps1     Password Guard and Bluetooth guard
  app\Feeds.ps1     nearby Wi-Fi, Bluetooth radar, keyboards, open ports, DNS / HTTPS checks
  app\Monitor.ps1   threat detectors, alerts, the live monitor loop
  app\Traffic.ps1   live traffic: this PC's speed and what each device on the network sends to it
  app\Ui.ps1        the dashboard window
  app\SelfTest.ps1  the self-test

  Internal names (firewall rule names, the settings backup in C:\ProgramData\WiFiShield) are kept
  from WiFi Shield 1.0 so a Shield that version 1 switched on carries straight over.
#>
param(
    [switch]$SelfTest,
    [switch]$ShowReport,
    [switch]$Restore,
    [switch]$Stop
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

# ----------------------------------------------------------------------------
# Settings
# ----------------------------------------------------------------------------
$script:AppName    = 'Nicell Shield'
$script:AppVersion = '2.1'
$script:ModDir     = $PSScriptRoot
$script:AppDir     = Split-Path -Parent $PSScriptRoot
if (-not $script:AppDir) { $script:AppDir = (Get-Location).Path }
$script:ScriptPath = $PSCommandPath
$script:SysDir     = Join-Path $env:SystemRoot 'System32'
$script:Netsh      = Join-Path $script:SysDir 'netsh.exe'
$script:Icacls     = Join-Path $script:SysDir 'icacls.exe'
$script:Notepad    = Join-Path $script:SysDir 'notepad.exe'
$script:DataDir    = Join-Path $env:ProgramData 'WiFiShield'
$script:StateFile  = Join-Path $script:DataDir 'state.json'
# Installed copy (Program Files): keep the log with the settings backup, not next to the program files.
$script:Installed  = $false
foreach ($pf in @($env:ProgramFiles, $env:ProgramW6432, [System.Environment]::GetEnvironmentVariable('ProgramFiles(x86)'))) {
    if ($pf -and $script:AppDir -and $script:AppDir.StartsWith([string]$pf, [System.StringComparison]::OrdinalIgnoreCase)) { $script:Installed = $true }
}
$script:LogFile    = Join-Path $script:AppDir 'NicellShield.log'
if ($script:Installed) { $script:LogFile = Join-Path $script:DataDir 'NicellShield.log' }
$script:IconFile   = Join-Path $script:ModDir 'nicell.ico'
$script:ShowReport = [bool]$ShowReport
$script:RulePrefix = 'WiFiShield-'
$script:RuleGroup  = 'Nicell Shield'
$script:WinHttpKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\WinHttp'
$script:InetSub    = 'Software\Microsoft\Windows\CurrentVersion\Internet Settings'

$script:Errors      = New-Object System.Collections.ArrayList
$script:Ui          = @{}
$script:Last        = $null
$script:UserInetKey = $null
$script:Mutex       = $null
$script:Dry         = $false   # self-test only: cmdlets run with -WhatIf, nothing is written
$script:DryJson     = $null

# Outbound traffic that should never leave the PC on a public Wi-Fi network.
$script:LeakRules = @(
    @{ Name = 'WiFiShield-Out-SMB';     Display = 'Nicell Shield - block file sharing (SMB) out';          Protocol = 'TCP'; Ports = @('445', '139') },
    @{ Name = 'WiFiShield-Out-NetBIOS'; Display = 'Nicell Shield - block NetBIOS name lookups out';        Protocol = 'UDP'; Ports = @('137', '138') },
    @{ Name = 'WiFiShield-Out-LLMNR';   Display = 'Nicell Shield - block LLMNR name lookups out';          Protocol = 'UDP'; Ports = @('5355') },
    @{ Name = 'WiFiShield-Out-mDNS';    Display = 'Nicell Shield - block mDNS name lookups out';           Protocol = 'UDP'; Ports = @('5353') },
    @{ Name = 'WiFiShield-Out-SSDP';    Display = 'Nicell Shield - block device discovery (SSDP, WSD) out'; Protocol = 'UDP'; Ports = @('1900', '3702') },
    @{ Name = 'WiFiShield-Out-DHCPv6';  Display = 'Nicell Shield - block DHCPv6 requests out';             Protocol = 'UDP'; Ports = @('547') }
)

# Used only while encrypted DNS is on: plain DNS may not leave through Wi-Fi.
$script:DnsRules = @(
    @{ Name = 'WiFiShield-Dns-UDP53'; Display = 'Nicell Shield - block unencrypted DNS (UDP 53) on Wi-Fi'; Protocol = 'UDP' },
    @{ Name = 'WiFiShield-Dns-TCP53'; Display = 'Nicell Shield - block unencrypted DNS (TCP 53) on Wi-Fi'; Protocol = 'TCP' }
)

# Quad9: non-profit resolver that also refuses to resolve known-malicious domains.
$script:DohTemplate = 'https://dns.quad9.net/dns-query'
$script:DohServers = @(
    @{ Ip = '9.9.9.9';         V6 = $false },
    @{ Ip = '149.112.112.112'; V6 = $false },
    @{ Ip = '2620:fe::fe';     V6 = $true },
    @{ Ip = '2620:fe::9';      V6 = $true }
)

$script:CoreNames = @{
    Firewall = 'Windows Firewall on'
    Public   = 'network set to Public'
    Inbound  = 'incoming connections blocked'
    Leak     = 'leaky LAN protocols blocked'
    Wpad     = 'proxy auto-discovery off'
}


# Load the parts of the app. If one is missing or damaged (for example quarantined by an antivirus), say so plainly.
foreach ($mod in @('Engine', 'Guard', 'Feeds', 'Traffic', 'Monitor', 'Ui', 'SelfTest')) {
    $modPath = Join-Path $script:ModDir ($mod + '.ps1')
    try {
        if (-not (Test-Path -LiteralPath $modPath)) { throw 'file not found' }
        . $modPath
    } catch {
        $modMsg = ('Nicell Shield cannot start: app\' + $mod + '.ps1 is missing or damaged (' + [string]$_.Exception.Message + ').' + "`r`n`r`n" + 'Install Nicell Shield again to repair it.')
        if ($Restore -or $Stop -or $SelfTest) {
            Write-Output $modMsg
        } else {
            try {
                Add-Type -AssemblyName System.Windows.Forms
                [void][System.Windows.Forms.MessageBox]::Show($modMsg, 'Nicell Shield', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
            } catch { }
        }
        exit 3
    }
}

try {
    if ($SelfTest) {
        Invoke-SelfTest
        if ($script:StFail -gt 0) { exit 1 }
        exit 0
    }
    if ($Stop) {
        $n = Stop-OtherInstances
        Write-Output ('Closed {0} running copy(ies) of Nicell Shield.' -f $n)
        # Encrypted DNS only works while the app is open: never leave it on behind a closed app.
        try {
            if (Test-IsAdmin) {
                $st = Get-State
                if ($st.Dns -and $st.Dns.Active) {
                    $r = Disable-SecureDns
                    Write-Output ('Encrypted DNS: ' + [string]$r.Msg)
                }
            }
        } catch { Write-Output ('Encrypted DNS could not be switched off: ' + $_.Exception.Message) }
        exit 0
    }
    if ($Restore) {
        exit (Invoke-Restore)
    }
    Start-App
} catch {
    try { Write-Log ('FATAL: ' + $_.Exception.Message + ' @ ' + $_.ScriptStackTrace) 'ERROR' } catch { }
    Show-Msg ('Nicell Shield hit an unexpected error and has to close:' + "`r`n`r`n" + $_.Exception.Message + "`r`n`r`n" + 'Details were written to NicellShield.log.') 'Error'
    exit 1
}
