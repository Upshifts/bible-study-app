Unicode true
SetCompressor /SOLID lzma
!include "MUI2.nsh"
!ifndef VER
!define VER "1.4"
!endif
Name "MOZA BUYING"
OutFile "MozaBuying-Setup.exe"
InstallDir "$LOCALAPPDATA\Programs\MozaBuying"
RequestExecutionLevel user
!define MUI_ICON "icon.ico"
!define MUI_UNICON "icon.ico"
!define MUI_FINISHPAGE_RUN "$INSTDIR\Moza Buying.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Open MOZA BUYING now"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
VIProductVersion "1.4.0.0"
VIAddVersionKey "ProductName" "MOZA BUYING"
VIAddVersionKey "FileDescription" "MOZA BUYING Setup"
VIAddVersionKey "FileVersion" "${VER}"
VIAddVersionKey "CompanyName" "UPSHIFTS"
VIAddVersionKey "LegalCopyright" "UPSHIFTS"
Section "Install"
  nsExec::Exec 'taskkill /F /IM "Moza Buying.exe"'
  Sleep 800
  SetOutPath "$INSTDIR"
  File /r "build\MozaBuying\*.*"
  WriteUninstaller "$INSTDIR\Uninstall MOZA BUYING.exe"
  CreateShortcut "$DESKTOP\MOZA BUYING.lnk" "$INSTDIR\Moza Buying.exe"
  CreateDirectory "$SMPROGRAMS\MOZA BUYING"
  CreateShortcut "$SMPROGRAMS\MOZA BUYING\MOZA BUYING.lnk" "$INSTDIR\Moza Buying.exe"
  CreateShortcut "$SMPROGRAMS\MOZA BUYING\Uninstall MOZA BUYING.lnk" "$INSTDIR\Uninstall MOZA BUYING.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\MozaBuying" "DisplayName" "MOZA BUYING"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\MozaBuying" "DisplayVersion" "${VER}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\MozaBuying" "Publisher" "UPSHIFTS"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\MozaBuying" "DisplayIcon" "$INSTDIR\Moza Buying.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\MozaBuying" "UninstallString" '"$INSTDIR\Uninstall MOZA BUYING.exe"'
SectionEnd
Section "Uninstall"
  nsExec::Exec 'taskkill /F /IM "Moza Buying.exe"'
  Sleep 800
  Delete "$DESKTOP\MOZA BUYING.lnk"
  RMDir /r "$SMPROGRAMS\MOZA BUYING"
  RMDir /r "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\MozaBuying"
SectionEnd
