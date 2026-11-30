# Changelog

## 2.1 (November 2026)
- New LIVE TRAFFIC panel: your download and upload speed with a one-minute graph, how many internet servers your PC is talking to, and one line per device on the network.
- New detector: port scan / probing (17 detectors in all).
- Evil-twin detection survives a forced disconnect and reconnect, follows roaming between access points, and no longer flags ordinary mesh networks.
- Captive portals no longer raise DNS or SSL-stripping alerts that never clear.
- Alerts no longer repeat every few seconds, and no longer leak from one network to the next.
- Bluetooth scanning recovers when Bluetooth is switched off and on, and waits 30 seconds before counting "new" devices.
- The settings backup is locked to administrators, and a tampered backup is refused.
- The uninstaller stops if it cannot put your settings back.
- The dashboard shrinks to fit small screens.
- First open-source release (GNU GPL v3).

Known limits in 2.1:
- Unsigned build: Windows Smart App Control, when it is On, blocks it.
- While Windows Firewall blocks incoming connections, the traffic panel cannot count what other devices send to your PC.
- Made for English-language Windows.

## 2.0 (November 2026)
- Full dashboard: shield status, protection modules, threat detectors, live feed, Wi-Fi radar, Bluetooth radar.
- Password guard: clear-text login block, HTTPS-only browsers, silent logon lock, WebDAV lock.
- Bluetooth and BadUSB detectors (Flipper Zero, pop-up spam, rogue keyboards, new pairings).
- Native launcher and one-file installer.

## 1.0 (November 2026)
- WiFi Shield: one-click public Wi-Fi lockdown and restore.
