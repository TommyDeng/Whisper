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

; 快捷方式的图标用单独的 .ico，文件名里带图标内容的校验值，图标一换文件名就跟着变。
; 不要改回指向 whisper.exe，也不要改成固定的名字：Windows 按“路径＋序号”缓存图标，
; 更新只是覆盖文件，路径没变，桌面上就一直是旧图标。
#define MyIconSource AddBackslash(SourcePath) + "..\..\windows\runner\resources\app_icon.ico"
#define MyIconFile "whisper-icon-" + Copy(GetMD5OfFile(MyIconSource), 1, 8) + ".ico"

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
; 没有文件关联，用它是为了装完后让资源管理器刷新图标（静默安装也会）。
ChangesAssociations=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
Source: "{#MyIconSource}"; DestDir: "{app}"; DestName: "{#MyIconFile}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\{#MyIconFile}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
; 没勾选、但桌面上已经有的，也重写一遍，让它指到新图标
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\{#MyIconFile}"; Check: WantsDesktopIcon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[Code]
function Shell_GetCachedImageIndex(IconPath: String; IconIndex: Integer; Flags: Cardinal): Integer;
external 'Shell_GetCachedImageIndexW@shell32.dll stdcall delayload';

procedure SHUpdateImage(HashItem: String; Index: Integer; Flags: Cardinal; ImageIndex: Integer);
external 'SHUpdateImageW@shell32.dll stdcall delayload';

function WantsDesktopIcon: Boolean;
begin
  Result := WizardIsTaskSelected('desktopicon') or
    FileExists(ExpandConstant('{autodesktop}\{#MyAppName}.lnk'));
end;

// 告诉资源管理器这个文件里的图标变了。做不到也不影响安装。
procedure RefreshIcon(FileName: String);
var
  ImageIndex: Integer;
begin
  try
    ImageIndex := Shell_GetCachedImageIndex(FileName, 0, 0);
    if ImageIndex >= 0 then
      SHUpdateImage(FileName, 0, 0, ImageIndex);
  except
    Log('没能刷新图标：' + GetExceptionMessage);
  end;
end;

// 用户自己建的、固定在任务栏的快捷方式，安装器改不到：有的指向 whisper.exe，有的是
// 从旧快捷方式复制来的，仍指着旧名字的 .ico。所以旧的 .ico 不删，把新图标盖进去。
procedure RefreshOtherShortcuts;
var
  Dir: String;
  FindRec: TFindRec;
begin
  Dir := ExpandConstant('{app}\');
  RefreshIcon(Dir + '{#MyAppExeName}');
  if not FindFirst(Dir + 'whisper-icon-*.ico', FindRec) then
    Exit;
  try
    repeat
      if CompareText(FindRec.Name, '{#MyIconFile}') <> 0 then
      begin
        CopyFile(Dir + '{#MyIconFile}', Dir + FindRec.Name, False);
        RefreshIcon(Dir + FindRec.Name);
      end;
    until not FindNext(FindRec);
  finally
    FindClose(FindRec);
  end;
end;

// 1.0.14 及更早版本自动更新时，用 update.bat 启动本安装器，装完再打开应用。那个脚本里的
// 中文路径会被读成乱码，弹出“找不到文件”。这里把脚本删掉（cmd 读不到后面的行就停了），
// 改由安装器打开应用。新版本的脚本叫 install.bat，自己会打开，不走这里。
procedure RelaunchAfterOldUpdate;
var
  Source: String;
  ResultCode: Integer;
begin
  if not WizardSilent then
    Exit;
  Source := ExpandConstant('{src}');
  if (Pos('whisper-update-', ExtractFileName(Source)) = 1) and DeleteFile(Source + '\update.bat') then
    ExecAsOriginalUser(ExpandConstant('{app}\{#MyAppExeName}'), '', '', SW_SHOWNORMAL, ewNoWait, ResultCode);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  case CurStep of
    ssPostInstall: RefreshOtherShortcuts;
    ssDone: RelaunchAfterOldUpdate;
  end;
end;
