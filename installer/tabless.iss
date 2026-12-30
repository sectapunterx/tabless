; Inno Setup script for Tabless. Builds a
; Windows installer around the portable windeployqt bundle produced by the
; CMake `portable` target.
;
; Invoked from CI (see .github/workflows/release.yml) with:
;   ISCC /DAppVersion=<tag> /DBundleDir=<abs path to build\tabless-portable> \
;        /F<output basename> installer\tabless.iss
;
; AppVersion / BundleDir are required defines; sensible fallbacks let the
; script also be opened directly in the Inno Setup IDE for local testing.

#ifndef AppVersion
  #define AppVersion "0.0.0-dev"
#endif
#ifndef BundleDir
  #define BundleDir "..\build\tabless-portable"
#endif

; A channel build (APP-309, /DChannel=feature or unstable) installs beside the
; user's own Tabless as a program of its own: its own AppId, folder, name and
; uninstaller, and none of the shared registrations below (URL schemes, login
; item, the old installs' leftovers), which its uninstall would otherwise take
; away from the real Tabless.
#ifdef Channel
  #define AppTitle "Tabless " + Channel
  #if Channel == "feature"
    #define AppIdValue "{{9B3E7C41-5A2D-4F8E-B6C1-3D7A9E2F4B18}"
  #else
    #define AppIdValue "{{C4A81F6E-2B9D-4E37-8F5A-6D1E3B7C9A25}"
  #endif
#else
  #define AppTitle "Tabless"
  #define AppIdValue "{{6F4C9E2A-3B7D-4E1F-9A6C-0D2B1E8F5A44}"
#endif

[Setup]
; Keep one entry and one uninstaller across all supported upgrades.
AppId={#AppIdValue}
AppName={#AppTitle}
AppVersion={#AppVersion}
; Use the desktop executable's numeric version even when the tag contains
; a leading v or a prerelease suffix. Keep the full tag in the product text.
VersionInfoVersion={#GetVersionNumbersString(AddBackslash(BundleDir) + "tabless.exe")}
VersionInfoProductTextVersion={#AppVersion}
AppPublisher=Tabless
; An upgrade keeps the existing install folder so shortcuts still work.
DefaultDirName={autopf}\{#AppTitle}
; Always ask where to install, also on an upgrade (prefilled with the folder
; of the previous install).
DisableDirPage=no
; "Install for all users" (Program Files, needs admin) stays the default;
; "only for me" installs anywhere without elevation. The in-app updater
; (APP-125) passes /ALLUSERS or /CURRENTUSER to stay in the mode the
; previous install used.
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=dialog commandline
DefaultGroupName={#AppTitle}
DisableProgramGroupPage=yes
SetupIconFile=..\design\brand-export\tabless\tabless.ico
UninstallDisplayIcon={app}\tabless.exe
UninstallDisplayName={#AppTitle}
OutputDir={#SourcePath}\Output
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional icons:"; Flags: unchecked

[InstallDelete]
; Retire the redirector that shipped with stable and channel installations.
Type: files; Name: "{app}\lowkey.exe"; Check: FileExists(ExpandConstant('{app}\tabless-updater.exe'))
#ifndef Channel
; Remove retired application files and the installer-managed shortcuts.
Type: filesandordirs; Name: "{autoprograms}\heap."
Type: files; Name: "{autoprograms}\heap..lnk"
Type: files; Name: "{autodesktop}\heap..lnk"
Type: files; Name: "{app}\heap.exe"
Type: filesandordirs; Name: "{autoprograms}\lowkey"
Type: files; Name: "{autoprograms}\lowkey.lnk"
Type: files; Name: "{autodesktop}\lowkey.lnk"
Type: files; Name: "{app}\lowkey-cli.exe"
Type: files; Name: "{app}\lowkey-updater.exe"
Type: files; Name: "{app}\lowkey-portable.txt"
#endif

[Files]
; Recursively pack the same files as the portable ZIP.
Source: "{#BundleDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
; The AppUserModelID is what Windows shows toasts under (APP-155); tabless.exe
; sets the same one on its process (NotificationCenter_win.cpp).
Name: "{group}\{#AppTitle}"; Filename: "{app}\tabless.exe"; AppUserModelID: "local.tabless.app"
Name: "{group}\Uninstall {#AppTitle}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppTitle}"; Filename: "{app}\tabless.exe"; AppUserModelID: "local.tabless.app"; Tasks: desktopicon

#ifndef Channel
[Registry]
; tabless:// — toast buttons start Tabless with a tabless://notify URI (APP-155).
; Tabless also registers it per user at startup; this covers the first toast.
Root: HKA; Subkey: "Software\Classes\tabless"; ValueType: string; ValueName: ""; ValueData: "URL:tabless"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\tabless"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\tabless\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\tabless.exe"" ""%1"""
; Tabless migrates earlier login entries on first start.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "tabless"; Flags: uninsdeletevalue dontcreatekey
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "lowkey"; Flags: uninsdeletevalue dontcreatekey
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "heap"; Flags: uninsdeletevalue dontcreatekey
#endif

[Run]
Filename: "{app}\tabless.exe"; Description: "Launch {#AppTitle}"; Flags: nowait postinstall skipifsilent
