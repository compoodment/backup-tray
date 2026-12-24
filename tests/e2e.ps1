param([switch]$IKnowThisIsATestPc)
$ErrorActionPreference = 'Stop'
if ($env:CI -ne 'true' -and !$IKnowThisIsATestPc) { throw 'Use only on a disposable test PC' }
$tools = $env:RUNNER_TEMP
if (!$tools) { throw 'Set RUNNER_TEMP to the prepared tools directory' }
$tree = (Resolve-Path "$PSScriptRoot\..").Path
$base = [IO.Path]::GetTempPath()
if ($base -notmatch '^[A-Za-z]:\\' -or $base -match '[%\r\n]') { throw 'Use local temporary storage' }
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
  $stream = [IO.File]::Open($path,'Open','Read','ReadWrite, Delete')
  try { [IO.StreamReader]::new($stream).ReadToEnd() | ConvertFrom-Json }
  finally { $stream.Dispose() }
}
function Stop-Child($child) {
  if ($child -and !$child.HasExited) { Stop-Process -Id $child.Id; $child.WaitForExit() }
}
function Start-Storage {
  $server.process = Start-Process $rc -ArgumentList "serve webdav `"$store`" --addr 127.0.0.1:$port --dir-cache-time 0s --log-level INFO --log-file `"$root\dav.log`"" -PassThru -NoNewWindow
  for ($i=0; $i -lt 100; $i++) {
    Require (!$server.process.HasExited) 'WebDAV exited'
    if ([IO.File]::Exists("$root\dav.log") -and (Select-String -LiteralPath "$root\dav.log" -Pattern 'Server started' -Quiet)) { return }
    Start-Sleep -Milliseconds 100
  }
  throw 'WebDAV did not start'
}
function Uploads {
  foreach ($line in (Get-Content -LiteralPath "$root\dav.log")) {
    if ($line -match '/(online|device)/(.+?): PUT from ') { $Matches[2] }
  }
}
function Save-Config {
  $path = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($cfg.dataDirectory))
  Require ($path -eq "$root\data" -and !((Get-Item -LiteralPath $path).Attributes -band 'ReparsePoint')) 'Unsafe data folder'
  Put "$root\config.local.json" ($cfg | ConvertTo-Json -Depth 6)
}
function Backup($expected='ok',$during) {
  Save-Config
  $before = if (Test-Path $status) { (Read-Json $status).run_id }
  while ((Get-Date -Format yyyy-MM-dd_HHmmss) -eq $before) { Start-Sleep -Milliseconds 100 }
  $line = "-NoProfile -File `"$PSScriptRoot\profile.ps1`" `"$root`""
  if ($cfg.sources -contains 'Documents') { $line += ' -Redirect' }
  $env:BACKUP_TEST_ROOT = $root
  $child = Start-Process "$PSHOME\powershell.exe" $line -PassThru -NoNewWindow -RedirectStandardError "$root\error.log"
  $null = $child.Handle
  try { if ($during) { & $during } } finally { $child.WaitForExit() }
  if (!(Test-Path $status)) { throw (Get-Content "$root\error.log" -Raw) }
  $run = Read-Json $status
  Require ($before -ne $run.run_id -and $run.state -eq $expected -and ($child.ExitCode -eq 0) -eq ($expected -eq 'ok')) `
    "Expected $expected, got $($run.state) in $($run.phase), exit $($child.ExitCode). $(Get-Content "$root\error.log" -Raw)"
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
  throw "Missed phase $phase"
}
function Scenario($label,$test,[switch]$Snapshot,[switch]$EmptyPassword) {
  $root = Join-Path $base "backup-$([guid]::NewGuid())"
  $env:PATH = $originalPath
  $passed = $false
  $server = @{}
  $tasks = [Collections.Generic.List[string]]::new()
  try {
    $data = "$root\data"
    $status = "$data\logs\status.json"
    $online = "$root\source"
    $store = "$root\store"
    $local = "$root\profile\Work"
    $env:LOCALAPPDATA = "$root\app"
    $packages = "$env:LOCALAPPDATA\Microsoft\WinGet\Packages"
    $env:RESTIC_CACHE_DIR = "$root\cache"
    $env:RCLONE_CONFIG = "$root\rclone.conf"
    $env:RCLONE_CACHE_DIR = "$root\cache"
    foreach ($dir in $packages,$local,$online,$data,$store) { [void][IO.Directory]::CreateDirectory($dir) }
    $rc = "$packages\rclone.exe"
    $restic = "$data\restic.exe"
    Copy-Item "$tools\rclone\rclone-v1.70.3-windows-amd64\rclone.exe" $rc
    Copy-Item "$tools\restic\restic_0.18.0_windows_amd64.exe" $restic
    Copy-Item $restic $packages
    Put "$local\one" 'first'
    Put "$local\two" 'second'
    Put "$online\stable" 'original'
    $id = [guid]::NewGuid()
    $cfg = @{
      dataDirectory=$data; language='en'; repository="$store\repo"; snapshotHost='test'; boxBytes='unknown'
      schedule=@{tasks=@("Hourly-$id","Manual-$id"); intervalHours=8}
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
    Require ($LASTEXITCODE -eq 0) 'restic init failed'
    & $test
    $passed = $true
  } catch {
    $script:failed++
    Write-Output "FAIL $label at line $($_.InvocationInfo.ScriptLineNumber) - $_"
  } finally {
    try {
      Stop-Child $server.process
      foreach ($name in $tasks) { Unregister-ScheduledTask -TaskName $name -Confirm:$false }
      if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
    } catch { $passed = $false; $script:failed++; Write-Output "FAIL $label cleanup - $_" }
    if ($passed) { Write-Output "PASS $label" }
  }
}

function Same($left,$right) {
  Require ((Get-FileHash -LiteralPath $left).Hash -eq (Get-FileHash -LiteralPath $right).Hash) "Content differs at $right"
}
Scenario 'copy twice and restore' {
  $null = Backup
  Same "$online\stable" "$store\online\stable"
  foreach ($file in 'one','two') { Same "$local\$file" "$store\device\Work\$file" }
  $count = @(Uploads).Count
  Require ($count -eq 3) "Expected three payload uploads, saw $count"
  $null = Backup
  Require (@(Uploads).Count -eq $count) 'Uploaded unchanged files'
  & $restic @options restore latest --target "$root\restore" | Out-Null
  Require ($LASTEXITCODE -eq 0) 'Restore failed'
  $files = @(Get-ChildItem "$root\restore" -File -Recurse)
  Require ($files.Count -eq 2) 'Expected two restored files'
  foreach ($file in $files) { Same "$local\$($file.Name)" $file.FullName }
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
  [IO.File]::WriteAllBytes("$online\large",[byte[]]::new(2MB))
  [IO.File]::WriteAllBytes("$online\other",[byte[]]::new(2MB))
  try {
    $run = Backup failed {
      Wait-Phase cloud1
      while (!$child.HasExited -and !@(Uploads).Count) { Start-Sleep -Milliseconds 10 }
      Require (!$child.HasExited) 'Missed transfer'
      Stop-Child $server.process
    }
    Require ($run.phase -eq 'cloud1') 'Storage loss did not interrupt the online copy'
  } finally { $env:RCLONE_BWLIMIT = $null }
  Move-Item "$root\dav.log" "$root\first.log"
  Start-Storage
  $null = Backup
  Require (!(Select-String -Path "$root\first.log","$root\dav.log" -Pattern '/(online/stable|device/.+): PUT from ')) 'Reuploaded trusted files'
  foreach ($file in (Get-ChildItem $online -File)) { Same $file.FullName "$store\online\$($file.Name)" }
  foreach ($file in 'one','two') { Same "$local\$file" "$store\device\Work\$file" }
}
foreach ($follow in $true,$false) {
  Scenario "redirected Documents, follow=$follow" {
    $cfg.sources = @('Documents')
    $cfg.copy.followMovedFolders = $follow
    [void][IO.Directory]::CreateDirectory("$root\profile\Documents")
    [void][IO.Directory]::CreateDirectory("$root\moved")
    Put "$root\profile\Documents\own" 'original'
    Put "$root\moved\away" 'redirected'
    $null = Backup
    $dest = "$store\device\Documents"
    if ($follow) {
      Same "$root\moved\away" "$dest\away"
      Same "$root\profile\Documents\own" "$dest-original\own"
    } else {
      Same "$root\profile\Documents\own" "$dest\own"
      Require (!(Test-Path "$dest\away") -and !(Test-Path "$dest-original")) 'Followed moved folder'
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
  Require ($check.result -eq 'OK' -and $check.lateFiles -eq 2) 'Expected two late files'
}
Scenario 'damaged storage' {
  $run = Backup failed { Wait-Phase verify; Put "$store\online\stable" 'damaged!' }
  Require ($run.result.reason -eq 'differences' -and (Read-Json "$data\logs\check.json").result -eq 'DIFFERENCES') 'Damage not reported'
}
foreach ($snapshot in $false,$true) {
  Scenario "exclusive lock, snapshot only=$snapshot" {
    $lock = @{}
    try {
      $run = Backup ok {
        if (!$snapshot) { Wait-Phase snapshot } else { Wait-Phase windows }
        $lock.file = [IO.File]::Open("$local\two",'Open','Read','None')
      }
      Require ($run.skipped.Count -eq 1 -and $run.skipped[0].path -match '[/\\]two$') 'Expected only two to be skipped'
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
    Require ($run.result.windows -eq 3 -and (Select-String -Path $run.log -Pattern 'access is denied|permission denied')) 'Expected access failure'
  } finally { Set-Acl $path $original }
} -Snapshot
Scenario 'empty password and conflicting file' {
  $null = Backup
  Put "$data\password.txt" 'unused'
  Require ((Backup failed).result.reason -eq 'passwordFile') 'Missing password file refusal'
} -Snapshot -EmptyPassword

function Register-BackupTasks($folder) {
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType S4U -RunLevel Limited
  foreach ($name in $cfg.schedule.tasks) {
    $params = @{TaskName=$name; Principal=$principal}
    $line = "-NoProfile -File `"$folder\backup.ps1`""
    if ($name -eq $cfg.schedule.tasks[0]) {
      $first = (Get-Date).Date.AddDays(1)
      $params.Trigger = New-ScheduledTaskTrigger -Once -At $first -RepetitionInterval (New-TimeSpan -Hours 1)
    } else { $line += ' -Force' }
    $params.Action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $line
    Register-ScheduledTask @params | Out-Null
    $tasks.Add($name)
  }
}
Scenario 'normal rights scheduled and on demand' {
  Copy-Item "$tree\src\*.ps1","$tree\src\version.txt" $root
  Register-BackupTasks $root
  $last = ''
  foreach ($name in $tasks) {
    Start-ScheduledTask -TaskName $name
    $deadline = (Get-Date).AddMinutes(3)
    do {
      Start-Sleep -Milliseconds 500
      $info = Get-ScheduledTaskInfo -TaskName $name
      $state = (Get-ScheduledTask -TaskName $name).State
      Require ((Get-Date) -lt $deadline) "Task timed out ($state)"
    } until ($state -eq 'Ready' -and $info.LastRunTime.Year -gt 2000)
    Require ($info.LastTaskResult -eq 0) "Task returned $($info.LastTaskResult)"
    $run = Read-Json $status
    Require ($run.state -eq 'ok' -and $run.run_id -ne $last) 'No fresh success'
    $last = $run.run_id
    Start-Sleep -Seconds 1
  }
} -Snapshot -EmptyPassword

Scenario 'signed update and rollback' {
  $AppRoot = "$root\old"
  Copy-Item "$tools\previous\src" $AppRoot -Recurse
  Copy-Item "$root\config.local.json" $AppRoot
  Register-BackupTasks $AppRoot
  $config = $cfg
  . "$AppRoot\update.ps1"
  $new = (Get-Content "$tree\src\version.txt" -Raw).Trim()
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [IO.Compression.ZipFile]::Open("$root\release.zip",'Create')
  try {
    $files = git -C $tree ls-files -- src examples README.md CHANGELOG.md LICENSE
    Require ($LASTEXITCODE -eq 0) 'Could not list release files'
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
  Require (!(& "$AppRoot\installed-version.ps1")) 'Unconfirmed version selected'
  $update.offer = $new
  try {
    Start-NewTray
    Require ($update.ready.WaitOne(60000)) 'Tray did not signal readiness'
    Step-Update
  } finally { Stop-Child $update.job.Process }
  $target = "$AppRoot\versions\$new"
  Require ((& "$AppRoot\installed-version.ps1") -eq "$target\src") 'Update not selected'
  Same "$tree\src\backup.ps1" "$target\src\backup.ps1"
  & "$PSHOME\powershell.exe" -NoProfile -File "$AppRoot\backup.ps1" -Force
  Require ($LASTEXITCODE -eq 0 -and (Read-Json $status).state -eq 'ok') 'Updated backup failed'
  $updatedRun = (Read-Json $status).run_id
  Start-Sleep -Seconds 1
  Move-Item $target "$root\removed"
  Require (!(& "$AppRoot\installed-version.ps1")) 'Rollback failed'
  & "$PSHOME\powershell.exe" -NoProfile -File "$AppRoot\backup.ps1" -Force
  $rolledBack = Read-Json $status
  Require ($LASTEXITCODE -eq 0 -and $rolledBack.state -eq 'ok' -and $rolledBack.run_id -ne $updatedRun) 'Old backup failed after rollback'
} -Snapshot -EmptyPassword
if ($failed) { exit 1 }
exit 0
