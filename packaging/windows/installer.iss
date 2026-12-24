; 耳语 Whisper Windows 安装脚本（Inno Setup 6）
; 用法：iscc /DMyAppVersion=1.0.0 packaging/windows/installer.iss
; 须先运行：flutter build windows --release

#ifndef MyAppVersion
#define MyAppVersion "1.0.2"
#endif

#define MyAppName "耳语 Whisper"
#define MyAppPublisher "TommyDeng"
#define MyAppURL "https://github.com/TommyDeng/Whisper"
#define MyAppExeName "whisper.exe"

[Setup]
AppId={{7A1F2B3C-4D5E-6F7A-8B9C-0D1E2F3A4B5C}}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={localappdata}\{#MyAppName}
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
OutputDir=output
OutputBaseFilename=Whisper-Setup-{#MyAppVersion}-x64
Compression=lzma
SolidCompression=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[Code]
// 1.0.14 及更早版本自动更新时，用 update.bat 启动本安装器，装完再打开应用。那个脚本里的
// 中文路径会被读成乱码，弹出“找不到文件”。这里把脚本删掉（cmd 读不到后面的行就停了），
// 改由安装器打开应用。新版本的脚本叫 install.bat，自己会打开，不走这里。
procedure CurStepChanged(CurStep: TSetupStep);
var
  Source: String;
  ResultCode: Integer;
begin
  if (CurStep <> ssDone) or not WizardSilent then
    Exit;
  Source := ExpandConstant('{src}');
  if (Pos('whisper-update-', ExtractFileName(Source)) = 1) and DeleteFile(Source + '\update.bat') then
    ExecAsOriginalUser(ExpandConstant('{app}\{#MyAppExeName}'), '', '', SW_SHOWNORMAL, ewNoWait, ResultCode);
end;
