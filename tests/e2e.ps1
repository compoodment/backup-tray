param([switch]$IKnowThisIsATestPc,[Parameter(Mandatory)][guid]$Id)
$ErrorActionPreference = 'Stop'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if ([Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw "Refusing elevated account $($identity.Name)"
}
$user = 'backup' + $Id.ToString('N').Substring(0,10)
if (!$IKnowThisIsATestPc -or $identity.Name -ne "$env:COMPUTERNAME\$user" -or
    $HOME -ne "$env:SystemDrive\Users\$user" -or $env:USERPROFILE -ne $HOME) {
  throw "Expected disposable profile for $user, got $($identity.Name) in $HOME"
}
$tree = (Resolve-Path "$PSScriptRoot\..").Path
$packages = "$tree\Microsoft\WinGet\Packages"
$rc = "$packages\rclone.exe"
$base = "$env:SystemDrive\backup-$Id"
$env:TEMP = $env:TMP = $base
$tasks = @("Hourly-$Id","Manual-$Id")
$failed = 0
$originalPath = $env:PATH
foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
  if ($key -match '^(RESTIC_|RCLONE_|HTTP_PROXY$|HTTPS_PROXY$|ALL_PROXY$)') {
    [Environment]::SetEnvironmentVariable($key,$null)
  }
}
$env:NO_PROXY = '127.0.0.1'

function Require($ok,$why) { if (!$ok) { throw $why } }
function Put($path,$value) { [IO.File]::WriteAllText($path,$value) }
function Read-Json($path) {
  # Let the backup replace status.json even while polling it.
  # While Windows swaps the file, it is missing or locked for a moment.
  $clock = [Diagnostics.Stopwatch]::StartNew()
  while ($true) {
    try { $stream = [IO.File]::Open($path,'Open','Read','ReadWrite, Delete'); break }
    catch [IO.IOException] { if ($clock.ElapsedMilliseconds -gt 2000) { throw }; Start-Sleep -Milliseconds 10 }
  }
  try { [IO.StreamReader]::new($stream).ReadToEnd() | ConvertFrom-Json }
  finally { $stream.Dispose() }
}
function Stop-Child($child) {
  if ($child -and !$child.HasExited) { Stop-Process -Id $child.Id; $child.WaitForExit() }
}
function Start-Storage {
  $server.process = Start-Process $rc -ArgumentList "serve webdav `"$store`" --addr 127.0.0.1:$port --dir-cache-time 0s --log-level INFO --log-file `"$root\dav.log`"" -PassThru -NoNewWindow
  for ($i=0; $i -lt 100; $i++) {
    if ($server.process.HasExited) { throw "WebDAV exited with code $($server.process.ExitCode)" }
    if ([IO.File]::Exists("$root\dav.log") -and (Select-String -LiteralPath "$root\dav.log" -Pattern 'Server started' -Quiet)) { return }
    Start-Sleep -Milliseconds 100
  }
  throw "No server start in $root\dav.log after 10s on port $port"
}
function Uploads {
  foreach ($line in (Get-Content -LiteralPath "$root\dav.log")) {
    if ($line -match '/(online|device)/(.+?): PUT from ') { $Matches[2] }
  }
}
function Save-Config {
  $path = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($cfg.dataDirectory))
  Require ($path -eq "$root\data" -and !((Get-Item -LiteralPath $path).Attributes -band 'ReparsePoint')) "Unsafe data folder [$path]"
  Put "$root\config.local.json" ($cfg | ConvertTo-Json -Depth 6)
}
function Backup($expected='ok',$during) {
  Save-Config
  $before = if (Test-Path $status) { (Read-Json $status).run_id }
  while ((Get-Date -Format yyyy-MM-dd_HHmmss) -eq $before) { Start-Sleep -Milliseconds 100 }
  # Only the literal profile folders are synthetic. Known folders use the real HKCU.
  $env:BACKUP_TEST_ROOT = $root
  $line = '-NoProfile -Command "$env:LOCALAPPDATA = $PWD.Path; Set-Variable HOME ($env:BACKUP_TEST_ROOT + ''\profile'') -Force; & .\src\backup.ps1 -Force -AppRoot $env:BACKUP_TEST_ROOT; exit $LASTEXITCODE"'
  $child = Start-Process "$PSHOME\powershell.exe" $line -WorkingDirectory $tree -PassThru -NoNewWindow -RedirectStandardError "$root\error.log"
  $null = $child.Handle
  try { if ($during) { & $during } } finally { $child.WaitForExit() }
  if (!(Test-Path $status)) { throw "No status, exit $($child.ExitCode). $(Get-Content "$root\error.log" -Raw)" }
  $run = Read-Json $status
  Require ($before -ne $run.run_id -and $run.state -eq $expected -and ($child.ExitCode -eq 0) -eq ($expected -eq 'ok')) `
    "Expected fresh $expected after [$before], got [$($run.run_id)] $($run.state), reason [$($run.result.reason)], skipped [$($run.skipped.path)] in $($run.phase), exit $($child.ExitCode). $(Get-Content "$root\error.log" -Raw)"
  $run
}
function Wait-Phase($phase) {
  while (!$child.HasExited) {
    if (Test-Path $status) {
      $record = Read-Json $status
      if ($record.owner -eq $child.Id -and $record.phase -eq $phase) { return }
    }
    Start-Sleep -Milliseconds 5
  }
  throw "Missed phase $phase, last [$($record.phase)], exit $($child.ExitCode)"
}
function Scenario($label,$test,[switch]$Snapshot,[switch]$EmptyPassword,[switch]$WithTasks) {
  $root = Join-Path $base "backup-$([guid]::NewGuid())"
  $env:PATH = $originalPath
  $passed = $false
  $server = @{}
  if ($WithTasks) { $root = "$base\tasks" }
  if (Test-Path -LiteralPath $root) { throw "Scratch folder already exists: $root" }
  try {
    $data = "$root\data"
    $status = "$data\logs\status.json"
    $online = "$root\source"
    $store = "$root\store"
    $local = "$root\profile\Work"
    $env:RESTIC_CACHE_DIR = "$root\cache"
    $env:RCLONE_CONFIG = "$root\rclone.conf"
    $env:RCLONE_CACHE_DIR = "$root\cache"
    foreach ($dir in $local,$online,$data,$store) { [void][IO.Directory]::CreateDirectory($dir) }
    $restic = "$packages\restic.exe"
    # Snapshot-only installations require their own restic beside the data.
    if ($Snapshot) {
      $restic = "$data\restic.exe"
      Copy-Item "$tree\restic-snapshot.exe" $restic
    }
    Put "$local\one" 'first'
    Put "$local\two" 'second'
    Put "$online\stable" 'original'
    $cfg = @{
      dataDirectory=$data; language='en'; repository="$store\repo"; snapshotHost='test'; boxBytes='unknown'
      schedule=@{tasks=$tasks; intervalHours=8}
      notifications=@{reminders=$false; storagePercent=80; overdueDays=2}
      sources=@($local); noPassword=[bool]$EmptyPassword
    }
    if (!$Snapshot) {
      $env:PATH = "$packages;$originalPath"
      $cfg.repository = 'rclone:dav:repo'
      $cfg.sources = @('Work')
      $cfg.copy = @{source='source:'; remote='dav:'; sourceFolder='online'; deviceFolder='device'; transfers=1}
      $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
      $listener.Start()
      $port = $listener.LocalEndpoint.Port
      $listener.Stop()
      Put $env:RCLONE_CONFIG "[source]`ntype = alias`nremote = $online`n[dav]`ntype = webdav`nvendor = other`nurl = http://127.0.0.1:$port/"
      Start-Storage
    }
    Save-Config
    $options = @('-r',$cfg.repository)
    if ($EmptyPassword) { $options += '--insecure-no-password' }
    else {
      Put "$data\password.txt" ([guid]::NewGuid().ToString())
      $options += '--password-file',"$data\password.txt"
    }
    & $restic @options init | Out-Null
    Require ($LASTEXITCODE -eq 0) "restic init exited $LASTEXITCODE"
    & $test
    $passed = $true
  } catch {
    $script:failed++
    Write-Output "FAIL $label at line $($_.InvocationInfo.ScriptLineNumber) - $_"
  } finally {
    try {
      Stop-Child $server.process
      # Only the synthetic restore can contain copied ACLs or read-only files.
      $restore = "$root\restore"
      if ([IO.Directory]::Exists($restore)) {
        icacls.exe $restore /reset /T /L | Out-Null
        if ($LASTEXITCODE) { throw "ACL reset failed for $restore ($LASTEXITCODE)" }
        Get-ChildItem -LiteralPath $restore -Force -File -Recurse | ForEach-Object { $_.IsReadOnly = $false }
      }
      if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
    } catch { $passed = $false; $script:failed++; Write-Output "FAIL $label cleanup - $_" }
    if ($passed) { Write-Output "PASS $label" }
  }
}

function Same($left,$right) {
  $expectedHash = (Get-FileHash -LiteralPath $left).Hash
  $actualHash = (Get-FileHash -LiteralPath $right).Hash
  Require ($expectedHash -eq $actualHash) "Expected $expectedHash from $left, got $actualHash at $right"
}
Scenario 'copy twice and restore' {
  $null = Backup
  Same "$online\stable" "$store\online\stable"
  foreach ($file in 'one','two') { Same "$local\$file" "$store\device\Work\$file" }
  $count = @(Uploads).Count
  Require ($count -eq 3) "Expected three payload uploads, saw $count"
  $null = Backup
  Require (@(Uploads).Count -eq $count) "Expected $count uploads, got [$(Uploads)]"
  & $restic @options restore latest --target "$root\restore" | Out-Null
  Require ($LASTEXITCODE -eq 0) "Restore exited $LASTEXITCODE"
  $restore = "$root\restore"
  $prefix = $local.Replace(':','')
  $expected = @()
  $parent = $prefix
  while ($parent) {
    $expected += "$parent\"
    $parent = [IO.Path]::GetDirectoryName($parent)
  }
  $expected += "$prefix\one","$prefix\two"
  $actual = @(Get-ChildItem -LiteralPath $restore -Force -Recurse | ForEach-Object {
    $relative = $_.FullName.Substring($restore.Length + 1)
    if ($_.PSIsContainer) { "$relative\" } else { $relative }
  })
  Require (!(Compare-Object $expected $actual -CaseSensitive)) "Expected [$expected], restored [$actual]"
  foreach ($file in 'one','two') { Same "$local\$file" "$restore\$prefix\$file" }
}
function Adopt {
  $cfg.copy.adoptExisting = $true
  $cfg.copy.adoptedAt = [datetimeoffset]::Now.AddDays(-1).ToString('o')
  [void][IO.Directory]::CreateDirectory("$store\device")
  Copy-Item $local "$store\device" -Recurse
  Copy-Item $online "$store\online" -Recurse
  Put "$online\different" 'longer'
  Put "$store\online\different" 'old'
  Put "$online\missing" 'missing'
  foreach ($file in (Get-ChildItem $local,$online -File)) { $file.LastWriteTime = (Get-Date).AddDays(-3) }
  Put "$online\recent" 'new'
  Put "$store\online\recent" 'old'
}
Scenario 'take over only changed files' {
  Adopt
  $null = Backup
  $names = (Uploads | Sort-Object) -join ','
  Require ($names -eq 'different,missing,recent') "Unexpected uploads [$names]"
  foreach ($file in 'different','missing','recent') { Same "$online\$file" "$store\online\$file" }
}
Scenario 'interrupted takeover and recovery' {
  Adopt
  $env:RCLONE_BWLIMIT = '512k'
  # The app sets retry counts explicitly. Bound the entire copy instead.
  $env:RCLONE_MAX_DURATION = '30s'
  [IO.File]::WriteAllBytes("$online\large",[byte[]]::new(2MB))
  [IO.File]::WriteAllBytes("$online\other",[byte[]]::new(2MB))
  try {
    $run = Backup failed {
      Wait-Phase cloud1
      while (!$child.HasExited -and !@(Uploads).Count) { Start-Sleep -Milliseconds 10 }
      if ($child.HasExited) { throw "Missed transfer, exit $($child.ExitCode), uploads [$(Uploads)]" }
      Stop-Child $server.process
    }
    Require ($run.phase -eq 'cloud1') "Expected failure in cloud1, got $($run.phase)"
  } finally { $env:RCLONE_BWLIMIT = $env:RCLONE_MAX_DURATION = $null }
  Move-Item "$root\dav.log" "$root\first.log"
  Start-Storage
  $null = Backup
  $unexpected = Select-String -Path "$root\first.log","$root\dav.log" -Pattern '/(online/stable|device/.+): PUT from '
  Require (!$unexpected) "Reuploaded trusted files [$($unexpected.Line)]"
  foreach ($file in (Get-ChildItem $online -File)) { Same $file.FullName "$store\online\$($file.Name)" }
  foreach ($file in 'one','two') { Same "$local\$file" "$store\device\Work\$file" }
}
Add-Type -Namespace Test -Name Shell -MemberDefinition @'
[DllImport("shell32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
public static extern int SHSetKnownFolderPath(ref Guid id, uint flags, IntPtr token, string path);
'@
function Set-Documents([string]$path) {
  $folder = [guid]'FDD39AD0-238F-46AF-ADB4-6C85480369C7'
  $hr = [Test.Shell]::SHSetKnownFolderPath([ref]$folder,0,[IntPtr]::Zero,$path)
  if ($hr) { throw "Cannot set Documents to $path (HRESULT $hr)" }
  $actual = & "$PSHOME\powershell.exe" -NoProfile -Command "[Environment]::GetFolderPath('MyDocuments','DoNotVerify')"
  Require ($LASTEXITCODE -eq 0 -and $actual -eq $path) "Expected Documents at $path, got [$actual], exit $LASTEXITCODE"
}
foreach ($follow in $true,$false) {
  Scenario "redirected Documents, follow=$follow" {
    $cfg.sources = @('Documents')
    $cfg.copy.followMovedFolders = $follow
    [void][IO.Directory]::CreateDirectory("$root\profile\Documents")
    [void][IO.Directory]::CreateDirectory("$root\moved")
    Put "$root\profile\Documents\own" 'original'
    Put "$root\moved\away" 'redirected'
    $previous = [Environment]::GetFolderPath('MyDocuments','Create')
    Require (![string]::IsNullOrEmpty($previous)) "Original Documents path was [$previous]"
    try {
      Set-Documents "$root\moved"
      $null = Backup
    } finally { Set-Documents $previous }
    $dest = "$store\device\Documents"
    if ($follow) {
      Same "$root\moved\away" "$dest\away"
      Same "$root\profile\Documents\own" "$dest-original\own"
    } else {
      Same "$root\profile\Documents\own" "$dest\own"
      Require (!(Test-Path "$dest\away") -and !(Test-Path "$dest-original")) "Unexpected destination entries [$(Get-ChildItem "$store\device" -Force -Recurse)]"
    }
  }
}
Scenario 'late edit and creation' {
  $null = Backup ok {
    Wait-Phase verify
    Put "$online\stable" 'modified'
    Put "$online\late" 'created'
  }
  $check = Read-Json "$data\logs\check.json"
  Require ($check.result -eq 'OK' -and $check.lateFiles -eq 2) "Expected OK and two late files, got $($check.result) and [$($check.lateFiles)]"
}
Scenario 'damaged storage' {
  $run = Backup failed { Wait-Phase verify; Put "$store\online\stable" 'damaged!' }
  $check = Read-Json "$data\logs\check.json"
  Require ($run.result.reason -eq 'differences' -and $check.result -eq 'DIFFERENCES') "Damage: reason [$($run.result.reason)], check [$($check.result)]"
}
foreach ($snapshot in $false,$true) {
  Scenario "exclusive lock, snapshot only=$snapshot" {
    $lock = @{}
    try {
      $run = Backup ok {
        if (!$snapshot) { Wait-Phase snapshot } else { Wait-Phase windows }
        $lock.file = [IO.File]::Open("$local\two",'Open','Read','None')
      }
      Require ($run.skipped.Count -eq 1 -and $run.skipped[0].path -match '[/\\]two$') "Expected only file two, skipped [$($run.skipped.path)], restic [$($run.result.restic)], Windows [$($run.result.windows)]"
    } finally { if ($lock.file) { $lock.file.Dispose() } }
  } -Snapshot:$snapshot
}
Scenario 'access denied' {
  $path = "$local\two"
  $original = Get-Acl $path
  $acl = Get-Acl $path
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
  $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($me,'ReadData','Deny'))
  try {
    Set-Acl $path $acl
    $run = Backup failed
    $denied = Select-String -Path $run.log -Pattern 'access is denied|permission denied' -Quiet
    Require ($run.result.windows -eq 3 -and $denied) "Expected access failure, Windows [$($run.result.windows)], denial logged [$denied]"
  } finally { Set-Acl $path $original }
} -Snapshot
Scenario 'empty password and conflicting file' {
  $null = Backup
  Put "$data\password.txt" 'unused'
  $reason = (Backup failed).result.reason
  Require ($reason -eq 'passwordFile') "Expected passwordFile, got [$reason]"
} -Snapshot -EmptyPassword

Scenario 'normal rights scheduled and on demand' {
  Copy-Item "$tree\src\*.ps1","$tree\src\version.txt" $root
  $last = ''
  foreach ($name in $tasks) {
    Start-ScheduledTask -TaskName $name
    $deadline = (Get-Date).AddMinutes(3)
    do {
      Start-Sleep -Milliseconds 500
      $info = Get-ScheduledTaskInfo -TaskName $name
      $state = (Get-ScheduledTask -TaskName $name).State
      Require ((Get-Date) -lt $deadline) "Task $name timed out ($state), last run [$($info.LastRunTime)], result [$($info.LastTaskResult)]"
    } until ($state -eq 'Ready' -and $info.LastRunTime.Year -gt 2000)
    Require ($info.LastTaskResult -eq 0) "Task returned $($info.LastTaskResult)"
    $run = Read-Json $status
    Require ($run.state -eq 'ok' -and $run.run_id -ne $last) "Task $name returned $($run.state), run [$($run.run_id)], previous [$last]"
    $last = $run.run_id
    Start-Sleep -Seconds 1
  }
} -Snapshot -EmptyPassword -WithTasks

Scenario 'signed update and rollback' {
  $AppRoot = $root
  Copy-Item "$tree\previous\src\*" $AppRoot -Recurse
  $config = $cfg
  . "$AppRoot\update.ps1"
  $new = (Get-Content "$tree\src\version.txt" -Raw).Trim()
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [IO.Compression.ZipFile]::Open("$root\release.zip",'Create')
  try {
    $files = Get-Content "$tree\release.txt" -Encoding UTF8
    foreach ($file in $files) {
      [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,"$tree\$file",$file)
    }
  } finally { $zip.Dispose() }
  $payload = [IO.File]::ReadAllBytes("$root\release.zip")
  $rsa = [Security.Cryptography.RSACryptoServiceProvider]::new(3072)
  try {
    $rsa.PersistKeyInCsp = $false
    Put $updateKey $rsa.ToXmlString($false)
    $signed = $rsa.SignData($payload,'SHA256')
  } finally { $rsa.Dispose() }
  function Get-Download($url) {
    if ($url -like '*.sig') { return ,$signed }
    return ,$payload
  }
  function Suspend-Tray {}
  function Exit-Tray {}
  Save-Update $new
  $selected = & "$AppRoot\installed-version.ps1"
  Require (!$selected) "Unconfirmed version selected, got [$selected]"
  $update.offer = $new
  try {
    Start-NewTray
    Require ($update.ready.WaitOne(60000)) "No readiness after 60s, tray exited [$($update.job.Process.HasExited)]"
    Step-Update
  } finally { Stop-Child $update.job.Process }
  $target = "$AppRoot\versions\$new"
  $selected = & "$AppRoot\installed-version.ps1"
  Require ($selected -eq "$target\src") "Expected $target\src, got [$selected]"
  Same "$tree\src\backup.ps1" "$target\src\backup.ps1"
  & "$PSHOME\powershell.exe" -NoProfile -File "$AppRoot\backup.ps1" -Force
  $updated = Read-Json $status
  Require ($LASTEXITCODE -eq 0 -and $updated.state -eq 'ok') "Updated backup exited $LASTEXITCODE, state [$($updated.state)]"
  $updatedRun = $updated.run_id
  Start-Sleep -Seconds 1
  Move-Item $target "$root\removed"
  $selected = & "$AppRoot\installed-version.ps1"
  Require (!$selected) "Rollback failed, got [$selected]"
  & "$PSHOME\powershell.exe" -NoProfile -File "$AppRoot\backup.ps1" -Force
  $rolledBack = Read-Json $status
  Require ($LASTEXITCODE -eq 0 -and $rolledBack.state -eq 'ok' -and $rolledBack.run_id -ne $updatedRun) "Rollback exit $LASTEXITCODE, state [$($rolledBack.state)], run [$($rolledBack.run_id)], previous [$updatedRun]"
} -Snapshot -EmptyPassword -WithTasks
if ($failed) { exit 1 }
exit 0
