NICELL SHIELD 2.1
Public Wi-Fi and Bluetooth defence for Windows 10 / 11  -  nicell.ie
==========================================================================================

START
-----
1. Open "Nicell Shield" from the Start menu or the Desktop shortcut and say Yes to the
   Windows administrator prompt (it needs that to change firewall and network settings).
2. Press ENGAGE SHIELD.
3. Once you are past any Wi-Fi login page, press SECURE DNS (Windows 11 only).
4. Leave the window open or minimised: the live monitor only runs while it is open.
5. Back on a network you trust: DISENGAGE puts every setting back as it was.

Nothing on your PC changes until you press ENGAGE SHIELD.
Free and open source (GNU GPL v3): github.com/0nicell/nicell-shield
Co-made with the help of Claude Fable 5.2 (Anthropic).

Windows may say "Windows protected your PC" or "Unknown publisher" the first time, because
the app is not signed with a paid certificate. Choose More info > Run anyway if you got
it from shield.nicell.ie or github.com/0nicell/nicell-shield.

If Windows says Smart App Control (or "an Application Control policy") blocked the app:
that Windows 11 protection only lets apps with a verified publisher signature start, and
this build does not have one yet. Windows Security > App & browser control > Smart App
Control shows whether it is On. Nicell Shield cannot run while it is On.

Made for English-language Windows 10 and Windows 11 (64-bit).


THE DASHBOARD
-------------
SHIELD STATUS        protection score and the current state (ARMED / PARTLY ARMED / OFF /
                     WARNING / THREAT DETECTED)
CONTROL              ENGAGE SHIELD, SECURE DNS, RESCAN / CLEAR (new scan, clears alerts),
                     DISENGAGE, KILL WI-FI (disconnect now), OPEN LOG, README
THIS DEVICE          keyboards, Bluetooth, open ports, sharing, antivirus, VPN
CURRENT LINK         network, security, access point, signal, router, DNS, DHCP, internet path
PROTECTION MODULES   every protection and whether it is on. Click one to read what it does.
THREAT DETECTORS     every attack the monitor watches for. Click one for the detail.
LIVE FEED            everything the app does and sees, newest at the bottom
WI-FI RADAR          networks in range: signal, channel, security. YOU = your network,
                     OPEN = no encryption, TOOL = named like an attack tool
BLUETOOTH RADAR      Bluetooth devices in range, strongest first. FLIPPER / TOOL / KEYBD
                     flags float to the top
LIVE TRAFFIC         your download and upload speed over the last minute, and one line per
                     device on the network saying what it is doing towards your PC


PASSWORD GUARD
--------------
What someone on the same network can do to get a password, and what stops it:

Read a login sent in clear text (FTP, Telnet, POP3, IMAP, SMTP 25, LDAP)
    -> CLEAR-TEXT LOGIN BLOCK: those protocols cannot leave over public Wi-Fi.
Strip HTTPS so a site loads over plain HTTP and you type into it
    -> HTTPS-ONLY BROWSERS: Chrome, Edge, Brave and Firefox insist on HTTPS and warn
       first. The browser will say "managed by your organisation": that is this setting.
    -> the SSL-stripping detector checks that well-known sites still redirect to HTTPS.
Trick Windows into silently sending your Windows login hash (fake file server, proxy,
intranet site or WebDAV share)
    -> LAN LEAK BLOCK (SMB and name lookups), PROXY DISCOVERY OFF, SILENT LOGON LOCK
       and WEBDAV LOCK close each channel.
Send you to a fake copy of a site by forging DNS
    -> SECURE DNS, plus the DNS-hijack detector, which checks two lookups whose real
       answers never change.
Present a fake certificate
    -> the HTTPS-interception detector checks real certificates on every scan.

What no tool can do: stop you typing a password into a fake page. A real Wi-Fi login page
never needs your email, Microsoft or Google password and never asks you to run a command.
Saved passwords in your browser are not reachable from the network at all; they are only
at risk if something gets to run on the PC, which is what the firewall, the keyboard
detectors and your antivirus are there for.


BLUETOOTH AND BADUSB
--------------------
FLIPPER ZERO / ATTACK TOOLS   a Flipper Zero in range announces itself by name and service
                              ID; other tools are matched by name. A renamed device with
                              custom firmware can hide from this.
BLUETOOTH POP-UP SPAM         floods of fake pairing adverts (Swift Pair, Apple, Fast Pair).
ROGUE BLUETOOTH KEYBOARD      a device advertising itself as a keyboard that you have not
                              paired. Combined with a Flipper/tool name it becomes a red alert:
                              that is BadUSB over Bluetooth (BadKB).
NEW KEYBOARD ATTACHED         any keyboard that appears while the app is running, USB or
                              Bluetooth. This is the one that catches a BadUSB gadget in the
                              act, including boards built on Arduino / Pico / similar chips.
NEW BLUETOOTH PAIRING         a device added to your paired list.
SWIFT PAIR LOCK               Windows stops offering "pair this device?" pop-ups.

The honest limit: Windows will not let anything type on your PC over Bluetooth unless a
pairing is accepted. The Shield removes the pop-up, warns you who is asking, and tells you
the moment a keyboard appears. Turning Bluetooth off in public removes the risk entirely,
and the radar shows that as green.


LIVE TRAFFIC
------------
DOWN / UP            your own speed right now, every second, with a one-minute graph.
ROUTER               your internet traffic and how many servers your PC is talking to.
Each other device    one line per device on the network: "quiet", or what your PC is
                     exchanging with it.
PROBING              a device whose connection attempts reached your PC on several
                     different ports within a minute. That is a port scan.

The honest limit: while Windows Firewall is blocking incoming connections (which is what
ENGAGE SHIELD switches on), Windows drops incoming packets before this panel can count
them. So with the Shield on you see your own traffic and who is on the network, not what
other devices are throwing at you - those attempts simply go nowhere.

It never shows, and cannot show, what other people's devices are doing on the internet:
Nicell Shield does not intercept anyone else's traffic. Only IPv4 traffic is listed per
device; the speed figures include everything.


NETWORK DETECTIONS
------------------
ARP spoofing, evil twin (same network name from different hardware or with different
security), rogue DHCP server or router swap, forged DNS answers, HTTPS interception, SSL
stripping, routes pushed to pull traffic out of a VPN, proxy hijack, repeated forced
disconnects (deauth), attack-tool network names, port scans, shield tampering.


WHAT IT CANNOT DO
-----------------
* It does not encrypt your traffic. Use a VPN or your phone hotspot for that.
* ARP spoofing, evil twins and Bluetooth tools are detected and reported, not jammed.
* Wi-Fi and Bluetooth radar need Windows Location services on (Windows hides nearby
  radio details otherwise).
* It is not an antivirus.
* SECURE DNS needs Windows 11. On Windows 10 it shows N/A.


WHAT ENGAGE SHIELD CHANGES
--------------------------
* Windows Firewall on; network set to Public; all incoming connections blocked
* SMB / NetBIOS / LLMNR / mDNS / SSDP / DHCPv6 blocked outbound on public Wi-Fi
* one more outbound block rule for clear-text login protocols on public Wi-Fi
* proxy auto-discovery (WPAD) off
* saved open networks no longer joined automatically
* Windows asks before signing in to a web server (Intranet zone logon = prompt)
* HttpsOnlyMode policy for installed browsers
* WebDAV client service disabled
* Swift Pair pop-ups off

DISENGAGE restores all of it from the backup in C:\ProgramData\WiFiShield\state.json
One exception, on purpose: if Windows Firewall was switched off before, it is left ON.


PRIVACY
-------
Nicell Shield collects nothing and sends nothing about you anywhere. It has no account,
no telemetry and no update check. To test the connection it makes a few ordinary requests:
the Windows connection test (msftconnecttest.com), certificate and HTTP-to-HTTPS checks
against microsoft.com, cloudflare.com, github.com and wikipedia.org, and two DNS lookups
(dns.google, one.one.one.one). With SECURE DNS on, your DNS lookups go to Quad9 (9.9.9.9)
over HTTPS.


UNINSTALL
---------
Settings > Apps > Nicell Shield > Uninstall (or Start menu > Nicell Shield > Uninstall).
The uninstaller first switches every protection off and puts your settings back, then
removes the app.


IF SOMETHING GOES WRONG
-----------------------
* A Wi-Fi login page will not open: switch SECURE DNS off, sign in, switch it on.
  If the browser warns that the login page is not secure, choose to continue: Wi-Fi login
  pages are plain HTTP by nature. Just never give one an account password.
* "Nicell Shield Self-test" (Start menu, or next to the app) runs a read-only check and
  opens a report. Nothing is changed. The report contains your network name, device
  addresses and the names of Bluetooth devices near you: read it before you send it
  to anyone.
* Everything the app does is in its log: press OPEN LOG.
* Manual resets: Settings > Network & internet > Wi-Fi > Hardware properties > DNS server
  assignment > Automatic.  Windows Defender Firewall with Advanced Security > Outbound
  Rules > delete the "Nicell Shield" rules.

Free and open source. If it helped, you can donate at revolut.me/0nicell
nicell.ie
