; assets/numkit.iss - Inno Setup 6 Windows Installer Script for NumKit

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef AppVersionNumeric
  #define AppVersionNumeric "1.0.0.0"
#endif
#ifndef ArchLabel
  #define ArchLabel "x64"
#endif
#ifndef StageDir
  #error "StageDir must be defined via /DStageDir=..."
#endif
#ifndef OutDir
  #error "OutDir must be defined via /DOutDir=..."
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "numkit-" + AppVersion + "-windows-" + ArchLabel + "-setup"
#endif

[Setup]
AppId={{8F6C3E1D-9B27-4E3A-B10F-6C4E7C14A8B2}
AppName=NumKit
AppVersion={#AppVersion}
AppVerName=NumKit {#AppVersion}
UninstallDisplayName=NumKit
AppPublisher=NumKit
AppPublisherURL=https://github.com/numkit/bundle
AppSupportURL=https://github.com/numkit/bundle/issues
AppUpdatesURL=https://github.com/numkit/bundle/releases
VersionInfoVersion={#AppVersionNumeric}
VersionInfoCompany=NumKit
VersionInfoDescription=NumKit Installer
VersionInfoCopyright=Copyright (c) NumKit Contributors (0BSD)
VersionInfoProductName=NumKit
VersionInfoProductVersion={#AppVersionNumeric}
VersionInfoProductTextVersion={#AppVersion}
AppCopyright=Copyright (c) NumKit Contributors (0BSD)
DefaultDirName={autopf}\NumKit
DefaultGroupName=NumKit
AllowNoIcons=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir={#OutDir}
OutputBaseFilename={#OutputBaseFilename}
#ifdef IconFile
SetupIconFile={#IconFile}
UninstallDisplayIcon={app}\bin\numkit_ide.exe
#endif
#ifdef LicenseFile
LicenseFile={#LicenseFile}
#endif
Compression=lzma2/fast
SolidCompression=no
WizardStyle=modern
ChangesEnvironment=yes
ChangesAssociations=yes
#if ArchLabel == "arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "addtopath"; Description: "Add NumKit CLI (bin\) to PATH"; GroupDescription: "System Integration:"
Name: "assocm"; Description: "Associate .m script files with NumKit IDE"; GroupDescription: "System Integration:"; Flags: unchecked

[Files]
Source: "{#StageDir}\bin\*"; DestDir: "{app}\bin"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#StageDir}\modules\*"; DestDir: "{app}\modules"; Flags: ignoreversion recursesubdirs createallsubdirs skipifsourcedoesntexist
Source: "{#StageDir}\VERSION"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "{#StageDir}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist

[Icons]
Name: "{group}\NumKit IDE"; Filename: "{app}\bin\numkit_ide.exe"; WorkingDir: "{userdocs}"; Comment: "Launch NumKit IDE"
Name: "{group}\NumKit CLI"; Filename: "{app}\bin\numkit.exe"; WorkingDir: "{userdocs}"; Comment: "Launch NumKit CLI / REPL"
Name: "{group}\{cm:UninstallProgram,NumKit}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\NumKit IDE"; Filename: "{app}\bin\numkit_ide.exe"; WorkingDir: "{userdocs}"; Tasks: desktopicon; Comment: "Launch NumKit IDE"

[Registry]
Root: HKA; Subkey: "Software\Classes\.m\OpenWithProgids"; ValueType: string; ValueName: "NumKit.ScriptFile"; ValueData: ""; Flags: uninsdeletevalue; Tasks: assocm
Root: HKA; Subkey: "Software\Classes\NumKit.ScriptFile"; ValueType: string; ValueName: ""; ValueData: "NumKit Script"; Flags: uninsdeletekey; Tasks: assocm
Root: HKA; Subkey: "Software\Classes\NumKit.ScriptFile\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\bin\numkit_ide.exe,0"; Tasks: assocm
Root: HKA; Subkey: "Software\Classes\NumKit.ScriptFile\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\numkit_ide.exe"" ""%1"""; Tasks: assocm

[Run]
Filename: "{app}\bin\numkit_ide.exe"; Description: "{cm:LaunchProgram,NumKit IDE}"; Flags: nowait postinstall skipifsilent; Check: FileExists(ExpandConstant('{app}\bin\numkit_ide.exe'))

[Code]
function GetEnvRootKey: Integer;
begin
  if IsAdminInstallMode then
    Result := HKEY_LOCAL_MACHINE
  else
    Result := HKEY_CURRENT_USER;
end;

function GetEnvSubKey: String;
begin
  if IsAdminInstallMode then
    Result := 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
  else
    Result := 'Environment';
end;

function NormalizePathEntry(const S: String): String;
begin
  Result := Uppercase(RemoveBackslashUnlessRoot(Trim(S)));
end;

procedure AddDirToPath(const DirPath: String);
var
  OrigPath, NewPath, NormTarget, Token: String;
  P: Integer;
  Found: Boolean;
  Remaining: String;
begin
  OrigPath := '';
  RegQueryStringValue(GetEnvRootKey, GetEnvSubKey, 'Path', OrigPath);
  NormTarget := NormalizePathEntry(DirPath);
  Found := False;
  Remaining := OrigPath;

  while Remaining <> '' do
  begin
    P := Pos(';', Remaining);
    if P > 0 then
    begin
      Token := Copy(Remaining, 1, P - 1);
      Delete(Remaining, 1, P);
    end
    else
    begin
      Token := Remaining;
      Remaining := '';
    end;
    if NormalizePathEntry(Token) = NormTarget then
    begin
      Found := True;
      Break;
    end;
  end;

  if not Found then
  begin
    if Trim(OrigPath) = '' then
      NewPath := DirPath
    else if Copy(OrigPath, Length(OrigPath), 1) = ';' then
      NewPath := OrigPath + DirPath
    else
      NewPath := OrigPath + ';' + DirPath;
    RegWriteExpandStringValue(GetEnvRootKey, GetEnvSubKey, 'Path', NewPath);
  end;
end;

procedure RemoveDirFromPath(const DirPath: String);
var
  OrigPath, NewPath, NormTarget, Token, Remaining: String;
  P: Integer;
begin
  OrigPath := '';
  if not RegQueryStringValue(GetEnvRootKey, GetEnvSubKey, 'Path', OrigPath) then
    Exit;

  NormTarget := NormalizePathEntry(DirPath);
  NewPath := '';
  Remaining := OrigPath;

  while Remaining <> '' do
  begin
    P := Pos(';', Remaining);
    if P > 0 then
    begin
      Token := Copy(Remaining, 1, P - 1);
      Delete(Remaining, 1, P);
    end
    else
    begin
      Token := Remaining;
      Remaining := '';
    end;

    if (Trim(Token) <> '') and (NormalizePathEntry(Token) <> NormTarget) then
    begin
      if NewPath <> '' then
        NewPath := NewPath + ';';
      NewPath := NewPath + Token;
    end;
  end;

  if NewPath <> OrigPath then
    RegWriteExpandStringValue(GetEnvRootKey, GetEnvSubKey, 'Path', NewPath);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and WizardIsTaskSelected('addtopath') then
    AddDirToPath(ExpandConstant('{app}\bin'));
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
    RemoveDirFromPath(ExpandConstant('{app}\bin'));
end;
