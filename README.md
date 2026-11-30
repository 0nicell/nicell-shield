# Nicell Shield

Public Wi-Fi and Bluetooth defence for Windows 10 and 11. Free and open source.

![The Nicell Shield dashboard, showing its built-in demo data](docs/dashboard-demo.png)

## Use it

1. Download `NicellShield-Setup-2.1.exe` from [Releases](../../releases/latest) and run it.
2. Open **Nicell Shield** and press **ENGAGE SHIELD**.
3. Past the Wi-Fi login page? Press **SECURE DNS** (Windows 11).
4. Back on a network you trust, press **DISENGAGE**. Every setting goes back the way it was.

Nothing on your PC changes until you press ENGAGE SHIELD.

**Before you download:** this build is not signed yet.
- Windows may say "Windows protected your PC". Choose **More info**, then **Run anyway**.
- If **Smart App Control** is On (Windows Security > App & browser control), Windows will not let an unsigned app start at all. Signed releases are planned; see the [code signing policy](CODE_SIGNING_POLICY.md).

Website: [shield.nicell.ie](https://shield.nicell.ie/)

## What ENGAGE SHIELD switches on

- Windows Firewall on, network set to Public, every incoming connection blocked
- SMB, NetBIOS, LLMNR, mDNS, SSDP and DHCPv6 blocked from leaving over public Wi-Fi
- Clear-text login protocols blocked (FTP, Telnet, POP3, IMAP, SMTP 25, LDAP)
- Proxy auto-discovery (WPAD) off
- Saved open networks no longer joined automatically
- Windows asks before signing in to a web server
- HTTPS-only mode in Chrome, Edge, Brave and Firefox
- WebDAV client off
- Swift Pair pop-ups off
- SECURE DNS (Windows 11, separate button): lookups go to Quad9 over HTTPS

The old values are saved first in `C:\ProgramData\WiFiShield\state.json`. DISENGAGE, or uninstalling, restores them. One exception, on purpose: a Windows Firewall that was switched off is left on.

## What the live monitor watches for

| On the network | Bluetooth and USB |
|---|---|
| ARP spoofing | Flipper Zero and similar tools |
| Evil twin hotspot | Bluetooth pop-up spam |
| Rogue DHCP / router swap | Rogue Bluetooth keyboard (BadKB) |
| DNS hijack | New keyboard attached (BadUSB) |
| HTTPS interception | New Bluetooth pairing |
| SSL stripping | |
| VPN bypass routes (TunnelVision) | **The app itself** |
| Proxy hijack | Shield tampering |
| Forced disconnects (deauth) | |
| Attack hardware on Wi-Fi | |
| Port scan / probing | |

Three live panels sit beside the detectors:

- **Wi-Fi radar:** every network in range, with signal, channel and security.
- **Bluetooth radar:** every Bluetooth device in range, strongest first.
- **Live traffic:** your download and upload speed, how many internet servers your PC is talking to, and the devices on the network.

## What it can't do

- It does not encrypt your traffic. Use a VPN or your phone's hotspot for that.
- It detects ARP spoofing, evil twins and Bluetooth tools. It does not jam them.
- A renamed Flipper on custom firmware can hide from the radar.
- It cannot stop you typing a password into a fake page.
- It is not an antivirus.
- The monitor only runs while the window is open.
- While Windows Firewall blocks incoming connections (which the Shield switches on), Windows drops incoming packets before the traffic panel can count them. You see your own traffic and who is on the network, not what other devices send at you.
- SECURE DNS needs Windows 11. The radars need Windows Location services on.
- Made for English-language Windows, 64-bit.

## Privacy

No account, no telemetry, no update check. Nothing is sent to Nicell. The app makes these connections and no others:

- `msftconnecttest.com`: the Windows "am I online" test
- `microsoft.com`, `cloudflare.com`, `github.com`, `wikipedia.org`: certificate and HTTP-to-HTTPS checks
- `dns.google`, `one.one.one.one`: two DNS lookups with known answers
- Quad9 (`9.9.9.9`): your DNS lookups, only with SECURE DNS on

## Build it yourself

On Linux (the same steps run in GitHub Actions, see `.github/workflows/build.yml`):

```sh
sudo apt-get install -y nsis llvm zip fonts-inter
python3 -m pip install ziglang pillow
cd build && sh build.sh
```

The installer and a portable zip land in `build/out/`.

| Folder | What is in it |
|---|---|
| `app/` | The app: Windows PowerShell 5.1 scripts, one per job (engine, guards, feeds, traffic, monitor, dashboard, self-test) |
| `build/` | The launcher (C), the installer script (NSIS), the icon and artwork generators |

There is nothing to install to run from source: put `app/` next to a shortcut that starts `powershell.exe -ExecutionPolicy Bypass -File app\NicellShield.ps1` as administrator. `-SelfTest` runs a read-only check and writes a report.

## Uninstall

Settings > Apps > Nicell Shield > Uninstall, or Start menu > Nicell Shield > Uninstall. The uninstaller first switches every protection off and puts your settings back, then removes the app.

## Code signing policy

Releases are not signed yet. An application to the SignPath Foundation's free open-source programme is being made; the [code signing policy](CODE_SIGNING_POLICY.md) says who can approve a release, how release files are built, and what the app sends over the network.

## Problems

Open an [issue](../../issues). The self-test report contains your network name and the names of nearby devices, so read it before you attach it anywhere public.

## Support the project

Nicell Shield is free and stays free. If it saved you some bother, you can donate at [revolut.me/0nicell](https://revolut.me/0nicell). Donations fund a signing certificate for this app and more free tools like it.

## Licence and credits

Copyright (C) 2026 Nicell. Free software under the [GNU General Public License v3.0](LICENSE): use it, change it and share it, as long as what you share stays open under the same licence and keeps this notice. No warranty.

Made by [Nicell](https://nicell.ie), Dungarvan, Ireland. Co-made with the help of Claude Fable 5.2 (Anthropic).
