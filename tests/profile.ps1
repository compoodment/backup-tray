# Run in a child process. Give only this process a different view of Documents.
param($Root,[switch]$Redirect)
$ErrorActionPreference = 'Stop'
if (!$Root -or $Root -ne $env:BACKUP_TEST_ROOT -or
    [IO.Path]::GetDirectoryName($Root) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or
    [IO.Path]::GetFileName($Root) -notmatch '^backup-[a-f0-9-]{36}$') { throw 'Use e2e.ps1' }
$cfg = Get-Content -LiteralPath "$Root\config.local.json" -Raw -Encoding UTF8 | ConvertFrom-Json
if ($cfg.dataDirectory -ne "$Root\data") { throw 'Unsafe data folder' }
Set-Variable HOME "$Root\profile" -Force
if ($HOME -ne "$Root\profile") { throw "Cannot isolate profile" }
if ($Redirect) {
  Add-Type -Namespace Test -Name Registry -MemberDefinition @'
[DllImport("advapi32.dll")]
public static extern int RegOverridePredefKey(IntPtr key, IntPtr replacement);
'@
  $user = [Microsoft.Win32.Registry]::CurrentUser
  $name = "BackupTest-$([guid]::NewGuid())"
  $view = $user.CreateSubKey($name,'ReadWriteSubTree','Volatile')
  $hkcu = [IntPtr](-2147483647)
  try {
    $shell = 'Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    $folders = $view.CreateSubKey($shell,'ReadWriteSubTree','Volatile')
    $folders.SetValue('Personal',"$Root\moved",'ExpandString')
    $folders.Dispose()
    if ([Test.Registry]::RegOverridePredefKey($hkcu,$view.Handle.DangerousGetHandle())) { throw 'Cannot isolate registry' }
    if ([Environment]::GetFolderPath('MyDocuments','DoNotVerify') -ne "$Root\moved") { throw 'Documents was not redirected' }
    & "$PSScriptRoot\..\src\backup.ps1" -Force -AppRoot $Root
  } finally {
    [void][Test.Registry]::RegOverridePredefKey($hkcu,[IntPtr]::Zero)
    $view.Dispose()
    $user.DeleteSubKeyTree($name)
  }
} else {
  & "$PSScriptRoot\..\src\backup.ps1" -Force -AppRoot $Root
}
exit $LASTEXITCODE
