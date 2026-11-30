#!/bin/sh
# Builds the Nicell Shield launchers, installer and portable zip on Linux (run from this folder).
# Output: out/NicellShield-Setup-<version>.exe and out/NicellShield-<version>-portable.zip
# Needs: python3 + pillow, zig (pip install ziglang), llvm-rc, makensis (apt install nsis), zip.
set -e
cd "$(dirname "$0")"
mkdir -p art out
python3 make_icon.py
python3 make_art.py
build_one() { # name level define description original-filename
  sed "s/@LEVEL@/$2/" app.manifest > "m_$1.manifest"
  sed "s/@MANIFEST@/m_$1.manifest/; s/@DESC@/$4/; s/@INTERNAL@/$1/; s/@ORIG@/$5/" app.rc.in > "r_$1.rc"
  rm -f "r_$1.res"; llvm-rc /no-preprocess /fo "r_$1.res" "r_$1.rc"
  python3 -m ziglang cc -target x86_64-windows-gnu -O2 -s -municode -Wl,--subsystem,windows $3 -Wall -Wextra launcher.c "r_$1.res" -o "out_$1.exe"
}
build_one app requireAdministrator "-DMODE_APP" "Nicell Shield" "Nicell Shield.exe"
build_one selftest asInvoker "-DMODE_SELFTEST" "Nicell Shield Self-test" "Nicell Shield Self-test.exe"
rm -rf stage && mkdir -p stage/app out
for f in ../app/*.ps1; do sed 's/\r$//; s/$/\r/' "$f" > "stage/app/$(basename "$f")"; done
cp nicell.ico stage/app/nicell.ico
cp out_app.exe "stage/Nicell Shield.exe"; cp out_selftest.exe "stage/Nicell Shield Self-test.exe"
sed 's/\r$//; s/$/\r/' README.txt > stage/README.txt; sed 's/\r$//; s/$/\r/' LICENSE.txt > stage/LICENSE.txt
makensis -V2 installer.nsi
rm -rf "out/Nicell Shield" && mkdir -p "out/Nicell Shield" && cp -r stage/* "out/Nicell Shield/"
(cd out && rm -f NicellShield-2.1-portable.zip && zip -r -q NicellShield-2.1-portable.zip "Nicell Shield" && rm -rf "Nicell Shield")
sha256sum out/NicellShield-Setup-2.1.exe out/NicellShield-2.1-portable.zip
