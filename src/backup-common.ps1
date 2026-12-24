function Read-Settings($file) {
  $cfg = [IO.File]::ReadAllText($file) | ConvertFrom-Json
  Confirm-Settings $cfg
  return $cfg
}

function Confirm-Settings($cfg) {
  if ($cfg.language -notin 'en','nl') { throw 'Set language to en or nl' }
  foreach ($value in $cfg.dataDirectory,$cfg.repository,$cfg.snapshotHost) {
    if ([string]::IsNullOrWhiteSpace($value)) { throw 'Set dataDirectory, repository and snapshotHost' }
  }
  if ($null -ne $cfg.includeFile) {
    if ($cfg.copy -or $null -ne $cfg.sources) { throw 'Use includeFile only for snapshots without sources' }
    if ($cfg.includeFile -isnot [string] -or !$cfg.includeFile.Trim() -or
        $cfg.includeFile -match '[\\/:*?"<>|\x00-\x1f]|[. ]$') { throw 'Set includeFile to a file name' }
  } else {
    if ($cfg.sources -isnot [array] -or !$cfg.sources.Count) { throw 'Set sources to a nonempty array' }
    foreach ($item in $cfg.sources) {
      if ($item -isnot [string] -or !$item.Trim() -or $item -match '[\r\n]') { throw 'Invalid source' }
    }
  }
  if ("$($cfg.boxBytes)" -ne 'unknown' -and "$($cfg.boxBytes)" -notmatch '^[1-9]\d*$') { throw 'Invalid boxBytes' }
  foreach ($setting in 'volumeSnapshot','weeklyRetention') {
    if ($null -ne $cfg.$setting -and $cfg.$setting -isnot [bool]) { throw "Set $setting to true or false" }
  }
  if ($null -ne $cfg.noPassword -and $cfg.noPassword -isnot [bool]) {
    if ($cfg.language -eq 'nl') { throw 'Gebruik true of false voor noPassword' }
    throw 'Set noPassword to true or false'
  }
  $plan = $cfg.schedule
  if ($plan.tasks -isnot [array] -or $plan.tasks.Count -ne 2 -or !$plan.tasks[0] -or !$plan.tasks[1] -or $plan.tasks[0] -eq $plan.tasks[1]) { throw 'Set two distinct task names' }
  if ($plan.dailyHours.Count) {
    if ($plan.intervalHours -or $plan.dailyHours -isnot [array]) { throw 'Choose one schedule' }
    foreach ($hour in $plan.dailyHours) {
      if ("$hour" -notmatch '^([0-9]|1[0-9]|2[0-3])$') { throw 'Invalid daily hour' }
    }
  } elseif ("$($plan.intervalHours)" -notmatch '^[1-9]\d*$') { throw 'Set dailyHours or intervalHours' }
  $rules = $cfg.notifications
  if ("$($rules.overdueDays)" -notmatch '^[1-9]\d*$' -or "$($rules.storagePercent)" -notmatch '^[1-9]\d*$' -or [int]$rules.storagePercent -gt 100 -or $rules.reminders -isnot [bool]) { throw 'Invalid notification rules' }
  if ($null -ne $cfg.updates -and ($cfg.updates.repository -notmatch '^\w[\w.-]*/\w[\w.-]*\z' -or $cfg.updates.check -isnot [bool])) {
    throw 'Set updates.repository to owner/name and updates.check to true or false'
  }
  if ($cfg.copy) {
    if ($cfg.copy.source -like "$($cfg.copy.remote)*") { throw 'Use separate source and destination remotes' }
    $copy = $cfg.copy
    $nl = $cfg.language -eq 'nl'
    foreach ($name in 'adoptExisting','followMovedFolders') {
      if ($null -ne $copy.$name -and $copy.$name -isnot [bool]) {
        if ($nl) { throw "Gebruik true of false voor copy.$name" }
        throw "Set copy.$name to true or false"
      }
    }
    if ($copy.adoptExisting -or $null -ne $copy.adoptedAt) {
      $date = [datetimeoffset]::MinValue
      if ($copy.adoptedAt -isnot [string] -or $copy.adoptedAt -notmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d(:\d\d(\.\d+)?)?(Z|[+-]\d\d:\d\d)?\z' -or
          ![datetimeoffset]::TryParse($copy.adoptedAt,[cultureinfo]::InvariantCulture,'None',[ref]$date)) {
        if ($nl) { throw 'Geef copy.adoptedAt als ISO-datum met tijd' }
        throw 'Set copy.adoptedAt to an ISO date and time'
      }
      if ($date -gt [datetimeoffset]::Now) {
        if ($nl) { throw 'copy.adoptedAt ligt in de toekomst' }
        throw 'copy.adoptedAt is in the future'
      }
    }
    if ($null -ne $copy.check -and ($copy.check -isnot [string] -or $copy.check -notin 'full','sample')) {
      if ($nl) { throw 'Kies full of sample voor copy.check' }
      throw 'Set copy.check to full or sample'
    }
    foreach ($name in 'checkSampleBytes','transfers','checkers') {
      $value = $copy.$name
      if ($null -eq $value) { continue }
      if (($value -isnot [int] -and $value -isnot [long]) -or $value -lt 1 -or ($name -ne 'checkSampleBytes' -and $value -gt [int]::MaxValue)) {
        if ($nl) { throw "Gebruik een positief geheel getal voor copy.$name" }
        throw "Set copy.$name to a positive integer"
      }
    }
    if (!$copy.source -or $copy.remote -notmatch '^[^:/\\]+:$' -or $copy.sourceFolder -eq $copy.deviceFolder) { throw 'Check copy remotes and folders' }
    foreach ($branch in 'sourceFolder','deviceFolder') {
      $destination = $copy.remote + $copy.$branch
      if ($cfg.repository -eq "rclone:$destination" -or $cfg.repository -like "rclone:$destination/*") { throw 'Keep the repository outside copy folders' }
    }
    foreach ($name in @($copy.sourceFolder,$copy.deviceFolder) + $cfg.sources) {
      if ($name -notmatch '^[\w][\w .-]*$' -or $name -in 'versions','status') { throw 'Invalid copy folder name' }
    }
    if ($cfg.wsl -or $cfg.gameBackup -or $cfg.weeklyRetention -or $cfg.probe -or $cfg.volumeSnapshot -or $cfg.excludeFile) {
      throw 'Copy mode cannot use snapshot-only options'
    }
  }
  if ($cfg.wsl) {
    foreach ($field in 'distribution','user','source','restic','dataDirectory') {
      if (!$cfg.wsl.$field) { throw "Missing wsl.$field" }
    }
  }
  if ($cfg.probe -and (!$cfg.probe.host -or !$cfg.probe.port -or !$cfg.probe.alternatePort -or !$cfg.probe.alternateRepository)) { throw 'Incomplete connection probe' }
}

$configPath = Join-Path $AppRoot 'config.local.json'
if ($SelfTest) { $configPath = Join-Path $PSScriptRoot '..\examples\copy.json' }
$config = Read-Settings $configPath
$dutch = $config.language -eq 'nl'
$isCloud = [bool]$config.copy
$base = [Environment]::ExpandEnvironmentVariables($config.dataDirectory)
$repo = [Environment]::ExpandEnvironmentVariables($config.repository)
$deviceTag = $config.snapshotHost
$StopTasks = $config.schedule.tasks
$dailyHours = @($config.schedule.dailyHours | Sort-Object { [int]$_ })
$intervalHours = [int]$config.schedule.intervalHours
$quota = if ("$($config.boxBytes)" -ne 'unknown') { [long]$config.boxBytes }
$warnPercent = [int]$config.notifications.storagePercent
$WarnDays = [int]$config.notifications.overdueDays
$folders = $config.sources
$boxRoot = $config.copy.remote
$cloudSource = $config.copy.source
$cloudFolder = $config.copy.sourceFolder
$deviceFolder = $config.copy.deviceFolder
$cloudFilter = @()
foreach ($pattern in $config.copy.exclude) { $cloudFilter += '--exclude',$pattern }
$versions = "${boxRoot}versions"
$remoteHistory = "${boxRoot}status/last-run.txt"
$usageDays = 8
$stampFormat = 'yyyy-MM-dd_HHmmss'
$checkpointName = 'last-good.txt'
$statusName = 'status.json'
$checkName = 'check.json'
$usageName = 'box-usage.txt'
$lockName = 'backup.lock'
$logsName = 'logs'
$packages = "$env:LOCALAPPDATA\Microsoft\WinGet\Packages"
$copyPattern = 'rclone.exe'
$snapshotPattern = 'restic*.exe'
$known = @{ Documents='MyDocuments'; Desktop='DesktopDirectory'; Pictures='MyPictures' }
$wsl = "$env:SystemRoot\System32\wsl.exe"
$stopName = 'stop-request.txt'
$progressFps = '0.5'
$historyName = 'history.txt'
$checkHistory = 'check-history.txt'
$rotationName = 'check-rotation.txt'
$sampleCount = 100
$checkTemp = "$env:TEMP\backup-check-"
$utf8 = [Text.UTF8Encoding]::new($false)

function Test-BackupDue($time,$anchor,$state) {
  if ($intervalHours) {
    return $state -eq 'running' -or !$anchor -or $time -ge ([datetime]$anchor).AddHours($intervalHours)
  }
  return $time.Hour -in $dailyHours -and ($state -eq 'running' -or !$anchor -or ([datetime]$anchor).Date -ne $time.Date)
}

function Save-Text($path, [string]$value) {
  $temp = "$path.$([guid]::NewGuid()).tmp"
  [IO.File]::WriteAllText($temp, $value, $utf8)
  if ([IO.File]::ReadAllText($temp,$utf8) -cne $value) { throw "Write verification failed: $path" }
  if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp,$path,[System.Management.Automation.Language.NullString]::Value) }
  else { [IO.File]::Move($temp,$path) }
}
function Read-Text($path,[switch]$Raw) {
  if (Test-Path -LiteralPath $path -ErrorAction Stop) {
    # While Windows swaps a file in Save-Text, it is missing or locked for a moment.
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
      try { $stream = [IO.File]::Open($path,'Open','Read','ReadWrite, Delete'); break }
      catch [IO.IOException] { if ($clock.ElapsedMilliseconds -gt 250) { throw }; Start-Sleep -Milliseconds 10 }
    }
    try {
      $reader = [IO.StreamReader]::new($stream,$utf8)
      if ($Raw) { return $reader.ReadToEnd() }
      return $reader.ReadToEnd().Trim()
    } finally { $stream.Dispose() }
  }
}
function Add-VerifiedLine($path,[string]$line) {
  Add-Content -LiteralPath $path -Encoding UTF8 -Value $line -ErrorAction Stop
  if ((Get-Content -LiteralPath $path -Encoding UTF8 -Tail 1 -ErrorAction Stop) -cne $line) {
    throw "History verification failed: $path"
  }
}
function Open-Lock($folder) {
  try { return [IO.File]::Open("$folder\$lockName",'OpenOrCreate','ReadWrite','None') }
  catch {
    if ($_.Exception.GetBaseException().HResult -ne -2147024864) { throw }
    return $null
  }
}
function Log([string]$message) {
  [IO.File]::AppendAllText($log, "$message" + [Environment]::NewLine, $utf8)
}
function Save-State {
  $json = $run | ConvertTo-Json -Compress -Depth 5
  Save-Text $statusPath $json
  if ((Read-Text $statusPath) -cne $json) { throw "Status verification failed: $statusPath" }
}
function Test-StopRequested {
  return $run.phase -notin 'publish','finishing' -and (Read-Text "$dir\$stopName") -ceq $run.started
}
function Confirm-Continue {
  # Only between commands, so restic can release its own repository lock.
  if (Test-StopRequested) { throw [OperationCanceledException]::new('Backup stop requested') }
}
function Set-Phase($key) {
  Confirm-Continue
  $run.phase = $key
  $run.offset = [IO.FileInfo]::new($log).Length
  Save-State
}
function Start-Record($checkpoint) {
  $env:RESTIC_PROGRESS_FPS = $progressFps
  $script:stamp = $now.ToString($stampFormat)
  $script:log = "$dir\$logsName\$stamp.log"
  if ($stamp -eq $previous.run_id -or (Test-Path -LiteralPath $log)) { throw "Run already recorded: $stamp" }
  $script:run = [ordered]@{
    run_id=$stamp; state='running'; phase='starting'; started=$now.ToString('o')
    checkpoint=$checkpoint; finished=$null; log=$log; result=@{new=0; changed=0}; offset=0
    last_ok=$previous.last_ok; last_ok_run=$previous.last_ok_run
    last_start=$previous.last_start; first=$previous.first; first_pass=$previous.first_pass
    skipped=$previous.skipped
    owner=$PID; owner_start=(Get-Process -Id $PID).StartTime.ToUniversalTime().Ticks.ToString()
  }
  if (!$run.first) { $run.first = $run.started }
  Save-State
  Log "Start $stamp"
}
function Finish-Record($state, $checkpoint, [switch]$Daily) {
  $run.finished = (Get-Date).ToString('o')
  $run.state = $state
  if ($state -eq 'ok') {
    $run.skipped = @($currentSkips.Values)
    $run.checkpoint = if ($Daily) { $run.finished } else { $checkpoint }
    $run.last_ok = $run.finished
    $run.last_ok_run = $stamp
    $run.last_start = $run.started
  } else {
    $run.skipped = $previous.skipped
    $run.checkpoint = $initialCheckpoint
    $run.last_ok = $previous.last_ok
    $run.last_ok_run = $previous.last_ok_run
    $run.last_start = $previous.last_start
    $run.first_pass = $previous.first_pass
  }
  Save-State
}
# Keep raw diagnostics in the run log. Only publish known failure categories.
function Get-FailureKind([string]$message) {
  switch -Regex ($message) {
    'no space left|disk full|quota exceeded|insufficient storage' { return 'space' }
    'access (is )?denied|permission denied|unauthorized' { return 'access' }
    'unable to create lock|already locked|repository is locked' { return 'locked' }
    'network is unreachable|connection refused|connection timed out|no such host|could not resolve hostname' { return 'connection' }
    'Missing backup summary' { return 'summary' }
    'No included paths available' { return 'paths' }
    'Executable not found|Could not run |Expected one .+ under ' { return 'tool' }
  }
}
function Invoke-Tool($exe,[string[]]$argv,[switch]$Capture,[switch]$Summary) {
  if ($run -and $run.state -eq 'running') { Confirm-Continue }
  # PS 5.1 turns native stderr into ErrorRecords. Keep warnings separate from JSON.
  if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Executable not found: $exe" }
  $ErrorActionPreference = 'Continue'
  $global:LASTEXITCODE = $null
  & $exe @argv 2>&1 | ForEach-Object {
    $ErrorActionPreference = 'Stop'
    if ($Capture -and $_ -is [string]) { $_ }
    else {
      Log "$_"
      if ($Summary) { Read-SnapshotLine "$_" }
    }
    $ErrorActionPreference = 'Continue'
  }
  if ($null -eq $global:LASTEXITCODE) { throw "Could not run $exe" }
  $script:code = $global:LASTEXITCODE
}
function Require-Tool($exe,[string[]]$argv) {
  Invoke-Tool $exe $argv
  if ($code -ne 0) { throw "$exe $($argv[0]) failed ($code)" }
}
function Find-Tool($pattern) {
  $found = @(Get-ChildItem -LiteralPath $packages -Filter $pattern -File -Recurse)
  if ($found.Count -ne 1) { throw "Expected one $pattern under $packages, found $($found.Count)" }
  Require-Tool $found[0].FullName @('version')
  return $found[0].FullName
}
function Initialize-Cloud {
  $script:rc = Find-Tool $copyPattern
  $script:restic = Find-Tool $snapshotPattern
  $env:PATH = (Split-Path $rc) + ';' + $env:PATH
  $env:RESTIC_REPOSITORY = $repo
}
function Test-LongSkip($skips,[datetimeoffset]$now) {
  foreach ($file in $skips) {
    if ([datetimeoffset]$file.since -le $now.AddDays(-7)) { return $true }
  }
  return $false
}
function Get-ProfileFolders($name) {
  $literal = Join-Path $HOME $name
  $path = $literal
  # followMovedFolders false keeps to the profile itself, for a PC whose moved folders are in the online copy already.
  if ($known.ContainsKey($name) -and $config.copy.followMovedFolders -ne $false) {
    $folderId = [Environment+SpecialFolder]($known[$name])
    $path = [Environment]::GetFolderPath($folderId, 'DoNotVerify')
    if (!$path) { throw "Cannot locate $name" }
  }
  if (Test-Path -LiteralPath $path -PathType Container) {
    @{name=$name; path=$path}
  } else { Log "Optional folder absent: $path" }
  # Include empty directories too, as in the main copy.
  if ($path.TrimEnd('\') -ne $literal -and (Test-Path -LiteralPath $literal -PathType Container)) {
    @{name="$name-original"; path=$literal}
  }
}
function Get-CopyJobs {
  $destinations = @{}
  if ($cloudSource) { @{name=$cloudFolder; src=$cloudSource; dst="$boxRoot$cloudFolder"; filter=$cloudFilter; local=$false} }
  foreach ($name in $folders) {
    foreach ($folder in (Get-ProfileFolders $name)) {
      $branch = "$deviceFolder/$($folder.name)"
      if ($destinations.ContainsKey($branch)) { throw "Duplicate copy destination: $branch" }
      $destinations[$branch] = $true
      @{name=$branch; src=$folder.path; dst="$boxRoot$branch"; filter=@(); local=$true}
    }
  }
}
function Test-VersionRemoval($name,$completed,$files,$current) {
  $date = [datetime]::MinValue
  if (![datetime]::TryParseExact($name,$stampFormat,[cultureinfo]::InvariantCulture,'None',[ref]$date)) { return $false }
  if ($completed -cnotcontains $name -or !$files.Count) { return $false }
  foreach ($file in $files) {
    $parts = $file.Path -split '/',2
    if ($parts.Count -ne 2 -or !$parts[1]) { return $false }
    $root = $parts[0] -creplace '-changed\z',''
    if ($root -cnotin $cloudFolder,$deviceFolder -or !$current.Contains("$root/$($parts[1])")) { return $false }
  }
  return $true
}
function Publish-Line($target,$line) {
  $ErrorActionPreference = 'Continue'
  $global:LASTEXITCODE = $null
  $line | & $rc rcat $target 2>&1 | ForEach-Object { Log "$_" }
  if ($global:LASTEXITCODE -ne 0) { throw "Upload to $target failed ($global:LASTEXITCODE)" }
  $ErrorActionPreference = 'Stop'
  $reply = @(Invoke-Tool $rc @('cat',$target) -Capture)
  if ($code -ne 0 -or $reply.Count -ne 1 -or $reply[0] -cne $line) { throw "Upload verification failed: $target ($code)" }
}

function Get-PackBytes($line) {
  # OpenSSH sftp ls -ln: mode, link count (always ? for remote files), owner, group, bytes, time, name.
  if ($line -match '^-\S+\s+(?:\d+|\?)\s+\S+\s+\S+\s+(\d+)\s+.+[ /\\][a-f0-9]{64}\s*$') {
    return [long]$Matches[1]
  }
  if ($line -notmatch '^(sftp> |$)') { throw 'Unexpected SFTP data listing' }
}

function Open-BackupLock($folder) {
  try { return Open-Lock $folder }
  catch {
    $failure = $_
    try {
      Add-VerifiedLine "$folder\$logsName\lock-errors.log" "$((Get-Date).ToString('o')) Backup lock failed: $failure"
    } catch { throw "Backup lock failed: $failure. Recording the failure also failed: $_" }
    throw
  }
}
