; Nicell Shield installer  -  nicell.ie
Unicode true
!include "MUI2.nsh"
!include "x64.nsh"
!include "LogicLib.nsh"
!include "WinVer.nsh"
!include "FileFunc.nsh"

!define APPNAME   "Nicell Shield"
!define APPVER    "2.1"
!define APPVER4   "2.1.0.0"
!define PUBLISHER "Nicell (nicell.ie)"
!define WEBSITE   "https://nicell.ie"
!define UNKEY     "Software\Microsoft\Windows\CurrentVersion\Uninstall\NicellShield"
!define PSEXE     "$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
!define DATADIR   "WiFiShield"

Name "${APPNAME}"
OutFile "out\NicellShield-Setup-${APPVER}.exe"
InstallDir "$PROGRAMFILES64\${APPNAME}"
RequestExecutionLevel admin
SetCompressor /SOLID lzma
ManifestDPIAware true
BrandingText "${APPNAME} ${APPVER}   nicell.ie"
ShowInstDetails show
ShowUninstDetails show

VIProductVersion "${APPVER4}"
VIAddVersionKey "ProductName" "${APPNAME}"
VIAddVersionKey "CompanyName" "${PUBLISHER}"
VIAddVersionKey "FileDescription" "${APPNAME} Setup"
VIAddVersionKey "FileVersion" "${APPVER4}"
VIAddVersionKey "ProductVersion" "${APPVER4}"
VIAddVersionKey "LegalCopyright" "(c) 2026 Nicell - nicell.ie"
VIAddVersionKey "OriginalFilename" "NicellShield-Setup-${APPVER}.exe"

; ---- look ----
!define MUI_ICON   "nicell-setup.ico"
!define MUI_UNICON "nicell-setup.ico"
!define MUI_BGCOLOR   "050506"
!define MUI_TEXTCOLOR "FFFFFF"
!define MUI_FORCECLASSICCONTROLS
!define MUI_HEADERIMAGE
!define MUI_HEADERIMAGE_RIGHT
!define MUI_HEADERIMAGE_BITMAP   "art\header.bmp"
!define MUI_HEADERIMAGE_UNBITMAP "art\header.bmp"
!define MUI_WELCOMEFINISHPAGE_BITMAP   "art\side.bmp"
!define MUI_UNWELCOMEFINISHPAGE_BITMAP "art\side.bmp"
!define MUI_ABORTWARNING

!define MUI_WELCOMEPAGE_TITLE "Nicell Shield ${APPVER}"
!define MUI_WELCOMEPAGE_TEXT "Protection for public Wi-Fi and Bluetooth: a one-press shield, a password guard, and a live monitor for the attacks people run on shared networks.$\r$\n$\r$\nSetup copies the app to this PC and adds Start menu and Desktop shortcuts. It changes no Windows settings. Protections switch on only when you press ENGAGE SHIELD, and DISENGAGE (or uninstalling) puts your settings back.$\r$\n$\r$\nClick Next to continue."

!define MUI_FINISHPAGE_TITLE "Nicell Shield is installed"
!define MUI_FINISHPAGE_TEXT "Open it from the Start menu or the Desktop shortcut, say Yes to the Windows administrator prompt, then press ENGAGE SHIELD when you are on public Wi-Fi.$\r$\n$\r$\nNothing has been changed on this PC yet."
!define MUI_FINISHPAGE_RUN "$INSTDIR\Nicell Shield.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Open Nicell Shield now"
!define MUI_FINISHPAGE_NOREBOOTSUPPORT

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "stage\LICENSE.txt"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!define MUI_UNCONFIRMPAGE_TEXT_TOP "Nicell Shield will first switch every protection off and put your Windows settings back as they were, then remove itself from this PC."
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_OK|MB_ICONSTOP "Nicell Shield needs 64-bit Windows 10 or Windows 11." /SD IDOK
    Abort
  ${EndIf}
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_OK|MB_ICONSTOP "Nicell Shield needs Windows 10 or Windows 11." /SD IDOK
    Abort
  ${EndIf}
  ; Always the admin-only Program Files folder (a /D= switch is ignored): the app runs as administrator,
  ; so its files must never sit somewhere a standard user can change them.
  StrCpy $INSTDIR "$PROGRAMFILES64\${APPNAME}"
FunctionEnd

Section "Nicell Shield" SecMain
  SectionIn RO
  SetShellVarContext all
  SetRegView 64

  ; upgrading: close a running copy first so it does not keep running the old files
  ${If} ${FileExists} "$INSTDIR\app\NicellShield.ps1"
    DetailPrint "Closing Nicell Shield if it is open..."
    nsExec::ExecToLog '"${PSEXE}" -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\app\NicellShield.ps1" -Stop'
    Pop $0
  ${EndIf}

  SetOverwrite on
  SetOutPath "$INSTDIR"
  File "stage\Nicell Shield.exe"
  File "stage\Nicell Shield Self-test.exe"
  File "stage\README.txt"
  File "stage\LICENSE.txt"
  SetOutPath "$INSTDIR\app"
  File "stage\app\Engine.ps1"
  File "stage\app\Feeds.ps1"
  File "stage\app\Guard.ps1"
  File "stage\app\Monitor.ps1"
  File "stage\app\NicellShield.ps1"
  File "stage\app\SelfTest.ps1"
  File "stage\app\Traffic.ps1"
  File "stage\app\Ui.ps1"
  File "stage\app\nicell.ico"
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  ; shortcuts (all users)
  SetOutPath "$INSTDIR"
  CreateDirectory "$SMPROGRAMS\${APPNAME}"
  CreateShortcut "$SMPROGRAMS\${APPNAME}\${APPNAME}.lnk" "$INSTDIR\Nicell Shield.exe" "" "$INSTDIR\Nicell Shield.exe" 0 SW_SHOWNORMAL "" "Public Wi-Fi and Bluetooth defence"
  CreateShortcut "$SMPROGRAMS\${APPNAME}\Nicell Shield Self-test.lnk" "$INSTDIR\Nicell Shield Self-test.exe" "" "$INSTDIR\Nicell Shield Self-test.exe" 0 SW_SHOWNORMAL "" "Read-only check that writes a report"
  CreateShortcut "$SMPROGRAMS\${APPNAME}\Read me.lnk" "$INSTDIR\README.txt"
  CreateShortcut "$SMPROGRAMS\${APPNAME}\Uninstall Nicell Shield.lnk" "$INSTDIR\Uninstall.exe"
  CreateShortcut "$DESKTOP\${APPNAME}.lnk" "$INSTDIR\Nicell Shield.exe" "" "$INSTDIR\Nicell Shield.exe" 0 SW_SHOWNORMAL "" "Public Wi-Fi and Bluetooth defence"

  ; Apps & features entry
  WriteRegStr HKLM "${UNKEY}" "DisplayName" "${APPNAME}"
  WriteRegStr HKLM "${UNKEY}" "DisplayVersion" "${APPVER}"
  WriteRegStr HKLM "${UNKEY}" "Publisher" "${PUBLISHER}"
  WriteRegStr HKLM "${UNKEY}" "DisplayIcon" "$INSTDIR\Nicell Shield.exe"
  WriteRegStr HKLM "${UNKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${UNKEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKLM "${UNKEY}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegStr HKLM "${UNKEY}" "URLInfoAbout" "${WEBSITE}"
  WriteRegDWORD HKLM "${UNKEY}" "NoModify" 1
  WriteRegDWORD HKLM "${UNKEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKLM "${UNKEY}" "EstimatedSize" "$0"
SectionEnd

Section "Uninstall"
  SetShellVarContext all
  SetRegView 64

  ; 1. put the user's Windows settings back before anything is removed
  StrCpy $1 "0"
  ${If} ${FileExists} "$INSTDIR\app\NicellShield.ps1"
    DetailPrint "Switching every protection off and putting your settings back..."
    nsExec::ExecToLog '"${PSEXE}" -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\app\NicellShield.ps1" -Restore'
    Pop $1
  ${EndIf}
  ${If} $1 != "0"
    MessageBox MB_YESNO|MB_ICONEXCLAMATION "Nicell Shield could not confirm that every setting was put back (code $1).$\r$\n$\r$\nNo  = keep Nicell Shield installed, so you can open it and press DISENGAGE.$\r$\nYes = remove it anyway." /SD IDNO IDYES remove_anyway
    Abort "Uninstall cancelled. Nothing was removed."
    remove_anyway:
  ${EndIf}

  ; 2. remove exactly the files Setup installed
  Delete "$INSTDIR\app\Engine.ps1"
  Delete "$INSTDIR\app\Feeds.ps1"
  Delete "$INSTDIR\app\Guard.ps1"
  Delete "$INSTDIR\app\Monitor.ps1"
  Delete "$INSTDIR\app\NicellShield.ps1"
  Delete "$INSTDIR\app\SelfTest.ps1"
  Delete "$INSTDIR\app\Traffic.ps1"
  Delete "$INSTDIR\app\Ui.ps1"
  Delete "$INSTDIR\app\nicell.ico"
  RMDir  "$INSTDIR\app"
  Delete "$INSTDIR\Nicell Shield.exe"
  Delete "$INSTDIR\Nicell Shield Self-test.exe"
  Delete "$INSTDIR\README.txt"
  Delete "$INSTDIR\LICENSE.txt"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir  "$INSTDIR"

  Delete "$SMPROGRAMS\${APPNAME}\${APPNAME}.lnk"
  Delete "$SMPROGRAMS\${APPNAME}\Nicell Shield Self-test.lnk"
  Delete "$SMPROGRAMS\${APPNAME}\Read me.lnk"
  Delete "$SMPROGRAMS\${APPNAME}\Uninstall Nicell Shield.lnk"
  RMDir  "$SMPROGRAMS\${APPNAME}"
  Delete "$DESKTOP\${APPNAME}.lnk"

  DeleteRegKey HKLM "${UNKEY}"

  ; self-test reports and pictures of the person uninstalling (they hold network names and addresses)
  SetShellVarContext current
  Delete "$LOCALAPPDATA\${APPNAME}\selftest-report.txt"
  Delete "$LOCALAPPDATA\${APPNAME}\dashboard-preview.png"
  Delete "$LOCALAPPDATA\${APPNAME}\dashboard-demo.png"
  RMDir  "$LOCALAPPDATA\${APPNAME}"
  SetShellVarContext all

  ; 3. the settings backup and log are only removed once the restore is confirmed
  ${If} $1 == "0"
    Delete "$APPDATA\${DATADIR}\state.json"
    Delete "$APPDATA\${DATADIR}\NicellShield.log"
    Delete "$APPDATA\${DATADIR}\NicellShield.log.old"
    Delete "$APPDATA\${DATADIR}\state.json.rejected"
    RMDir  "$APPDATA\${DATADIR}"
  ${EndIf}
SectionEnd
