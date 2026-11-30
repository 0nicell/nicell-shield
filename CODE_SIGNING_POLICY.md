# Code signing policy

Status: an application to the SignPath Foundation open-source programme is being made. Until it is approved, releases are **not signed**.

Once approved, Windows release files will use:

> Free code signing provided by [SignPath.io](https://signpath.io), certificate by [SignPath Foundation](https://signpath.org).

## Team roles

- Committers and reviewers: [@0nicell](https://github.com/0nicell)
- Approvers: [@0nicell](https://github.com/0nicell)

Every change from anyone else comes in as a pull request and is reviewed before it is merged. Every release is approved by hand.

## What is signed, and how it is built

- Only this project's own files: `Nicell Shield.exe`, `Nicell Shield Self-test.exe`, the installer `NicellShield-Setup-<version>.exe` and its uninstaller.
- Release files are built from this repository by the GitHub Actions workflow in [`.github/workflows/build.yml`](.github/workflows/build.yml). Nothing that is not in this repository goes into a release.
- Every release lists the SHA-256 of each file in `SHA256SUMS.txt`.

## Privacy policy

Nicell Shield has no account, no telemetry and no update check. It collects no personal data and sends none to the project or anyone else.

To tell whether the network is tampering with the connection, the app makes these ordinary requests while it is running, and no others: the Windows connection test (`msftconnecttest.com`), certificate and HTTP-to-HTTPS checks against `microsoft.com`, `cloudflare.com`, `github.com` and `wikipedia.org`, and two DNS lookups (`dns.google`, `one.one.one.one`). With SECURE DNS switched on by the user, DNS lookups go to Quad9 (`9.9.9.9`) over HTTPS.

## Changes to your system

Nicell Shield changes Windows settings only when you press ENGAGE SHIELD or SECURE DNS, and lists what it changes in the README. DISENGAGE, or uninstalling, puts them back.
