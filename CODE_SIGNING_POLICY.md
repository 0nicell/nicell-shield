# Code signing policy

Status: releases are **not signed yet**. This page says how they will be signed once a certificate is in place.

- Release files are built from this repository by the GitHub Actions workflow in `.github/workflows/build.yml`. Nothing that is not in this repository goes into a release.
- Only the project's own files are signed: `Nicell Shield.exe`, `Nicell Shield Self-test.exe`, the installer and its uninstaller.
- Every release lists the SHA-256 of each file.

## Roles
- Author, reviewer and approver of every release: Oisin at Nicell ([@0nicell](https://github.com/0nicell)).

## Privacy
Nicell Shield collects no personal data and sends none anywhere. The complete list of connections it makes is in the README under Privacy.
