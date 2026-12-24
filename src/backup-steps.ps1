function Get-RepositoryOptions {
  if ($config.noPassword) {
    if (Test-Path -LiteralPath "$base\password.txt" -ErrorAction Stop) {
      $run.result.reason = 'passwordFile'
      if ($dutch) { throw 'Gebruik noPassword niet samen met password.txt' }
      throw 'Cannot use noPassword with password.txt'
    }
    '--insecure-no-password'
  }
}

function Set-Awake([uint32]$flags) {
  if (!('BackupTray.Power' -as [type])) {
    Add-Type -Namespace BackupTray -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);'
  }
  if (![BackupTray.Power]::SetThreadExecutionState($flags)) { throw 'SetThreadExecutionState failed' }
}

function Invoke-AwakeBackup {
  # ES_CONTINUOUS, ES_SYSTEM_REQUIRED and ES_DISPLAY_REQUIRED.
  Set-Awake 2147483651
  try {
    if ($isCloud) { Invoke-CopyBackup } else { Invoke-SnapshotBackup }
  } finally { Set-Awake 2147483648 }
}

# PowerShell wraps JSON on stderr in ErrorRecords. Read both streams as text.
function Read-SnapshotLine([string]$line) {
  $line = $line.TrimStart([char]0xFEFF).Trim()
  if (!$line) { return }
  if (!$line.StartsWith('{')) { $diagnostics.unknown = $true; return }
  $eventData = $line | ConvertFrom-Json
  switch ($eventData.message_type) {
    'summary' {
      $run.result.new += [long]$eventData.files_new
      $run.result.changed += [long]$eventData.files_changed
      $run.result.summaries++
    }
    'status' {
      if ($eventData.error_count -gt $diagnostics.countSeen) { $diagnostics.countSeen = $eventData.error_count }
    }
    'exit_error' {
      if (!$run.result.reason) { $run.result.reason = Get-FailureKind $eventData.message }
      if ($eventData.code -ne 3) { $diagnostics.unknown = $true }
    }
    'error' {
      $message = $eventData.error.message
      $locked = '(?:^|: )(?:the process cannot access the file because (?:it is being used by another process|another process has locked a portion of the file)|het proces (?:heeft geen toegang tot|kan geen toegang krijgen tot) het bestand omdat (?:het bestand |dit )?door een ander proces wordt gebruikt|sharing violation|lock violation|file is (?:locked|in use)|device or resource busy|text file busy)\.?\z'
      if ($eventData.during -ne 'archival' -or [string]::IsNullOrWhiteSpace($eventData.item) -or
          $eventData.item -match '[/\\]$' -or $message -match 'readdir|read directory|access (is )?denied|permission denied' -or
          $message -notmatch $locked) {
        $diagnostics.unknown = $true
      } else { $diagnostics.files.Add($eventData.item) }
    }
    default { $diagnostics.unknown = $true }
  }
}

function Test-SkippedFile($set,$path) {
  # An archival error can also refer to a directory. Require a file on
  # the same system where restic reported the error.
  if ($set -ne 'wsl') {
    if ($path -match '^/([a-z])/(.*)$') { $path = "$($Matches[1]):\$($Matches[2])" }
    return (Test-Path -LiteralPath $path -PathType Leaf -ErrorAction Stop)
  }
  $savedCode = $code
  try {
    Invoke-Tool $wsl ($linux + @('test','-f',$path))
    return $code -eq 0
  } finally { $script:code = $savedCode }
}

function Invoke-SnapshotSet($set,$exe,$arguments) {
  $diagnostics = @{files=[Collections.Generic.List[string]]::new(); unknown=$false; countSeen=0}
  Invoke-Tool $exe $arguments -Summary
  $run.result[$set] = $code
  if ($code -eq 0) { return $true }
  if ($code -ne 3 -or $diagnostics.unknown -or !$diagnostics.files.Count -or
      $diagnostics.countSeen -gt $diagnostics.files.Count) { return $false }
  foreach ($path in $diagnostics.files) {
    if (!(Test-SkippedFile $set $path)) { return $false }
    $since = $run.started
    foreach ($old in $previous.skipped) {
      if ($old.set -eq $set -and $old.path -ceq $path) { $since = $old.since; break }
    }
    $currentSkips["$set|$path"] = @{set=$set; path=$path; since=$since}
  }
  $run.result[$set + 'Skipped'] = $true
  return $true
}

function Get-CopyLimits($copy = $config.copy) {
  $transfers = if ($copy.transfers) { $copy.transfers } else { 2 }
  $checkers = if ($copy.checkers) { $copy.checkers } else { 4 }
  '--transfers',"$transfers",'--checkers',"$checkers",'--timeout','5m','--retries','3','--low-level-retries','10'
}

function Confirm-ListingItem($item) {
  if ($item.Path -isnot [string] -or !$item.Path -or $item.Path -match '[\r\n]|^/|(^|/)\.\.?(/|$)' -or
      ($item.Size -isnot [long] -and $item.Size -isnot [int]) -or $item.Size -lt 0) { throw 'Invalid inventory path or size' }
}

function Get-DestinationSizes($job) {
  $json = (Invoke-Tool $rc @('lsjson',$job.dst,'--recursive','--files-only') -Capture) -join "`n"
  if ($code -ne 0 -or $json -notmatch '^\s*\[') { throw "Destination listing failed for $($job.name) ($code)" }
  $sizes = [Collections.Generic.Dictionary[string,long]]::new([StringComparer]::Ordinal)
  foreach ($item in ($json | ConvertFrom-Json)) {
    Confirm-ListingItem $item
    $sizes.Add($item.Path,$item.Size)
  }
  if (!$sizes.psbase.Count) { throw "Empty destination listing for $($job.name)" }
  return $sizes
}

function Get-SourceHash($item) {
  if ($item.Hashes -and ($item.Hashes.PSObject.Properties.Value -join '')) {
    return ($item.Hashes | ConvertTo-Json -Compress)
  }
}

function Get-SourceFingerprint($item) {
  $hash = Get-SourceHash $item
  if ($hash) { return $hash }
  if ($config.copy.adoptExisting -and $item.ModTime) { return "$($item.Size)|$($item.ModTime)" }
}

# A remote without common hashes can silently compare only lengths. Remember
# source hashes and force changed paths even when their dates did not move.
function Invoke-ContentCopy($job,$options,$inventory) {
  $list = @('lsjson',$job.src,'--recursive','--files-only','--hash')
  if ($job.local) { $list += '--hash-type','MD5' }
  $json = (Invoke-Tool $rc ($list + $job.filter) -Capture) -join "`n"
  if ($code -ne 0 -or $json -notmatch '^\s*\[') { throw "Listing hashes failed for $($job.name) ($code)" }
  $old = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $prior = Read-Text $inventory
  $options += @(Get-CopyLimits)
  $adopting = $config.copy.adoptExisting -and (!$prior -or $prior -match '^\[\s*\]$')
  $pending = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  if ($config.copy.adoptExisting) {
    if ($adopting) {
      $sizes = Get-DestinationSizes $job
      $cutoff = [datetimeoffset]$config.copy.adoptedAt
    }
    $retry = Read-Text "$inventory.pending"
    if ($retry) { foreach ($path in ($retry | ConvertFrom-Json)) { [void]$pending.Add($path) } }
  }
  if ($prior) {
    foreach ($item in ($prior | ConvertFrom-Json)) {
      $old.Add($item.Path,(Get-SourceFingerprint $item))
    }
  }
  $changed = [Collections.Generic.List[string]]::new()
  foreach ($item in ($json | ConvertFrom-Json)) {
    if ($config.copy.adoptExisting) { Confirm-ListingItem $item }
    elseif (!$item.Path -or $item.Path -match '[\r\n]') { throw 'Invalid inventory path' }
    if ($adopting) {
      if (!$item.ModTime) { throw "Missing source date for $($item.Path)" }
      $different = !$sizes.ContainsKey($item.Path) -or $sizes[$item.Path] -ne $item.Size -or [datetimeoffset]$item.ModTime -gt $cutoff
    } else {
      $fingerprint = Get-SourceFingerprint $item
      $different = !$fingerprint -or $old[$item.Path] -cne $fingerprint
    }
    if ($different -or $pending.Contains($item.Path)) { $changed.Add($item.Path) }
  }
  # A source rollback after an interrupted write must force another transfer.
  # Keep the last good inventory (or its absence) intact during adoption.
  if ($config.copy.adoptExisting) {
    Save-Text "$inventory.pending" (ConvertTo-Json -InputObject $changed.ToArray() -Compress)
  } else { Save-Text $inventory '[]' }
  if ($changed.Count) {
    $pathsFile = "$inventory.paths"
    Save-Text $pathsFile ($changed -join "`n")
    # The listing already applied exclusions. rclone forbids mixing filters.
    Invoke-Tool $rc ($options + @('--ignore-times','--files-from-raw',$pathsFile))
    if ($code -ne 0) { throw "Copy failed for $($job.name) ($code)" }
  }
  # Also restore missing files and create empty folders.
  if ($config.copy.adoptExisting) { $options += '--size-only' }
  Invoke-Tool $rc ($options + $job.filter)
  if ($code -eq 0) {
    Save-Text $inventory $json
    if ($config.copy.adoptExisting) { Save-Text "$inventory.pending" '[]' }
  }
}

function Invoke-CopyBackup {
  Initialize-Cloud
  $paths = @()
  $index = 0
  foreach ($job in (Get-CopyJobs)) {
    $index++
    $kind = if ($job.local) { 'device' } else { 'cloud' }
    Set-Phase "$kind$index"
    $archive = "$versions/$stamp/$($job.name)"
    $options = @('copy',$job.src,$job.dst,'--backup-dir',$archive,'--create-empty-src-dirs',
                 '--use-json-log','--stats','2s','--log-level','INFO')
    $identity = [Text.Encoding]::UTF8.GetBytes("$($job.src)|$($job.dst)")
    $id = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($identity))
    $inventory = "$dir\state\$id.json"
    Invoke-ContentCopy $job $options $inventory
    $run.result[$kind] = $code
    if ($code -ne 0) { throw "Copy failed for $($job.name) ($code)" }
    if ($job.local) { $paths += $job.src } else { $online = $job; $onlineInventory = $inventory }
  }
  if (!$paths.Count) { throw 'No included paths available' }
  Set-Phase 'snapshot'
  $arguments = @('backup','--json','--host',$deviceTag,'--exclude-caches') + $repositoryOptions + @('--') + $paths
  if (!(Invoke-SnapshotSet 'restic' $restic $arguments)) { throw "Snapshot failed ($code)" }
  if ($run.result.summaries -ne 1) { throw 'Missing backup summary' }
  Invoke-WeeklyCheck $online $onlineInventory

  try {
    $options = @('size',$boxRoot,'--json')
    foreach ($pattern in $config.copy.ignoreUsage) { $options += '--exclude',$pattern }
    $size = Invoke-Tool $rc $options -Capture
    if ($code -ne 0) { throw "Reading destination size failed ($code)" }
    $bytes = ($size -join ' ' | ConvertFrom-Json).bytes
    if ($null -eq $bytes -or $bytes -lt 0) { throw 'Invalid destination size' }
    Save-Text "$dir\$usageName" "$bytes $((Get-Date).ToString('o'))"
  } catch [OperationCanceledException] { throw }
  catch { Log "Destination storage usage unavailable: $_" }
  Set-Phase 'publish'
  Publish-Line $remoteHistory "$stamp OK"
  Add-VerifiedLine $history "$stamp OK"
  Save-Text "$dir\$checkpointName" $run.started
}

function Get-IncludedPaths {
  $lines = $folders
  if ($config.includeFile) {
    $lines = Get-Content -LiteralPath (Join-Path $base $config.includeFile) -Encoding UTF8 -ErrorAction Stop
  }
  foreach ($line in $lines) {
    if ($config.includeFile) {
      $path = $line.Trim()
      if (!$path -or $path.StartsWith('#')) { continue }
    } else {
      $path = [Environment]::ExpandEnvironmentVariables($line)
    }
    if (!(Test-Path -LiteralPath $path)) {
      Log "Missing included path: $path"
      $run.result.missing++
    } else { $path }
    # A listed standard folder also covers its redirected location.
    foreach ($name in $known.Keys) {
      if ($path.TrimEnd('\') -eq (Join-Path $HOME $name)) {
        foreach ($folder in (Get-ProfileFolders $name)) {
          if ($folder.path.TrimEnd('\') -ne $path.TrimEnd('\')) { $folder.path }
        }
      }
    }
  }
}

function Invoke-SnapshotBackup {
  Require-Tool $restic @('version')
  $script:games = 'disabled'
  if ($lud) {
    Set-Phase 'games'
    $script:games = Ludusavi
  }
  Log "Game saves: $games"
  Set-Phase 'wait'
  if ($box -and !(WaitForBox)) {
    $repo = $alternate
    $env:RESTIC_REPOSITORY = $repo
    Log 'Using alternate SFTP port'
  }
  # A missing explicit source fails the run.
  Set-Phase 'windows'
  $paths = @(Get-IncludedPaths | Select-Object -Unique)
  if (!$paths.Count) { throw 'No included paths available' }
  # UTF-8 without BOM, for restic
  Save-Text $resolved (($paths -join "`n") + "`n")
  $windowsOK = Invoke-SnapshotSet 'windows' $restic (@('backup','--json') + $group + $windowsOptions + $connection)
  $windowsSummaries = $run.result.summaries
  $linuxOK = $true
  Log "Windows exit $code"
  # 2. The WSL home, by the Linux restic inside WSL (native file system, Linux owners and modes kept)
  if ($config.wsl) {
    Set-Phase 'wsl'
    Require-Tool $wsl ($linux + @($linuxRestic,'version'))
    $command = @('env',"RESTIC_PROGRESS_FPS=$progressFps",'RESTIC_PACK_SIZE=64',$linuxRestic,'-r',$repo,'backup','--json')
    $linuxOK = Invoke-SnapshotSet 'wsl' $wsl ($linux + $command + $group + $linuxOptions + $connection + $linuxHome)
    Log "WSL exit $code"
  }
  # Exit codes of restic: 0 fine, 3 = snapshot made but some files could not be read, anything else failed.
  if (!$windowsOK -or !$linuxOK -or $run.result.missing) {
    throw 'One or more backup sets incomplete, skipping retention'
  }
  if ($windowsSummaries -ne 1 -or $run.result.summaries -ne (1 + [int][bool]$config.wsl)) { throw 'Missing backup summary' }
  Set-Phase 'finishing'
  if ($config.weeklyRetention) {
    # A file that is always locked is missing from every new snapshot. Old ones may hold its last copy.
    if (Test-LongSkip $currentSkips.Values (Get-Date)) { Log 'Retention skipped: a file has been locked for seven days or more' }
    else { Update-Retention }
  }
  Add-VerifiedLine $history "$stamp OK"
  try { Measure-RepositoryUsage } catch { Log "Repository storage usage unavailable: $_" }
}

function Select-CheckFiles($job) {
  $remaining = if ($config.copy.checkSampleBytes) { [long]$config.copy.checkSampleBytes } else { 5000000000L }
  $json = (Invoke-Tool $rc (@('lsjson',$job.src,'--recursive','--files-only') + $job.filter) -Capture) -join "`n"
  if ($code -ne 0 -or $json -notmatch '^\s*\[') { throw "Sample listing failed ($code)" }
  $files = $json | ConvertFrom-Json
  $random = [Random]::new()
  for ($i = $files.Count; $i -gt 0; $i--) {
    $index = $random.Next($i)
    $item = $files[$index]
    $files[$index] = $files[$i-1]
    Confirm-ListingItem $item
    if ($item.Size -le $remaining) {
      $remaining -= $item.Size
      $item.Path
    }
  }
}

function Get-CheckIndex($json) {
  if (!$json -or $json -notmatch '^\s*\[') { throw 'Invalid source inventory' }
  $index = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  foreach ($item in ($json | ConvertFrom-Json)) {
    Confirm-ListingItem $item
    $index.Add($item.Path,$item)
  }
  return $index
}

function Test-LateFile($before,$current) {
  if (!$before -or !$current) { return $true }
  $oldHash = Get-SourceHash $before
  $newHash = Get-SourceHash $current
  if ($oldHash -and $newHash) {
    return $oldHash -cne $newHash
  }
  return $before.Size -ne $current.Size -or ($before.ModTime -and $current.ModTime -and $before.ModTime -cne $current.ModTime)
}

function Invoke-WeeklyCheck($job,$inventory) {
  $path = "$dir\$logsName\$checkName"
  $saved = Read-Text $path
  $last = if ($saved) { $saved | ConvertFrom-Json }
  $kind = if ($config.copy.check -eq 'sample') { 'sample' } else { 'full' }
  if ($last.kind -eq $kind -and $last.result -eq 'OK' -and $last.source -ceq $job.src -and $last.destination -ceq $job.dst -and
      ([datetime]$last.when).AddDays(7) -gt $now) { return }
  Set-Phase 'verify'
  $report = "$dir\$logsName\$stamp"
  $options = @('check',$job.src,$job.dst,'--one-way')
  $reportOptions = @('--use-json-log','--stats','2s','--log-level','INFO','--error',"$report.errors",
                     '--differ',"$report.differences",'--missing-on-dst',"$report.missing")
  $reportOptions += @(Get-CopyLimits)
  $check = @{kind=$kind; when=$now.ToString('o'); result='NOT CHECKED'; source=$job.src; destination=$job.dst}
  $late = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $copied = $null
  $steps = if ($kind -eq 'sample') { 'sizes','sample' } else { 'full' }
  try {
    foreach ($step in $steps) {
      $mode = if ($step -eq 'sizes') { '--size-only' } else { '--download' }
      if ($step -eq 'sample') { $sample = @(Select-CheckFiles $job) }
      for ($round = 0; $round -le 3; $round++) {
        $command = $options + $mode + $reportOptions
        if ($step -eq 'sample') {
          $sample = @($sample | Where-Object { !$late.Contains($_) })
          $check.sampleFiles = $sample.Count
          Save-Text "$report.sample" ($sample -join "`n")
          if (!$sample.Count) { break }
          $command += '--files-from-raw',"$report.sample"
        } else {
          $command += $job.filter
          if ($late.Count) {
            $patterns = foreach ($name in $late) {
              # rclone trims filter lines. A final space must be inside a character class.
              $literal = $name -replace '([\\*?\[\]{}])','\$1'
              '/' + ($literal -replace '(\s)$','[$1]')
            }
            Save-Text "$report.exclude" ($patterns -join "`n")
            $command += '--exclude-from',"$report.exclude"
          }
        }
        foreach ($suffix in 'differences','missing','errors') { Save-Text "$report.$suffix" '' }
        Invoke-Tool $rc $command
        $exitCode = $code
        $reported = @(foreach ($suffix in 'differences','missing') {
          foreach ($line in ((Read-Text "$report.$suffix" -Raw) -split '\r?\n')) {
            if ($line) { $line }
          }
        })
        $errors = Read-Text "$report.errors" -Raw
        if (!$reported.Count -and !$errors -and $exitCode -eq 0) { break }
        if ($reported.Count) {
          if ($null -eq $copied) { $copied = Get-CheckIndex (Read-Text $inventory) }
          $list = @('lsjson',$job.src,'--recursive','--files-only','--hash') + $job.filter
          $json = (Invoke-Tool $rc $list -Capture) -join "`n"
          if ($code -ne 0) { throw "Listing hashes failed for $($job.name) ($code)" }
          $current = Get-CheckIndex $json
          $previousCount = $late.Count
          $unknown = $false
          foreach ($name in $reported) {
            # In neither list: a file that came and went, or a name read wrongly. Look again, never leave it out.
            if (!$copied[$name] -and !$current[$name]) { $unknown = $true }
            elseif (Test-LateFile $copied[$name] $current[$name]) { [void]$late.Add($name) }
            else {
              $check.result = 'DIFFERENCES'
              $run.result.reason = 'differences'
            }
          }
          if (!$errors -and $check.result -ne 'DIFFERENCES' -and $round -lt 3 -and ($unknown -or $late.Count -gt $previousCount)) { continue }
        }
        throw "Online verification failed ($exitCode): $($check.result)"
      }
    }
    $check.result = 'OK'
  } finally {
    $check.lateFiles = $late.Count
    Save-Text $path ($check | ConvertTo-Json -Compress)
    if ($late.Count) { Log "Weekly check: $($late.Count) source files changed after copying" }
  }
}

# Snapshots older than the cut, but never one of the newest few of its own set (host and tags).
function Get-ExpiredSnapshots($snapshots, [datetime]$cut, [int]$keep) {
  foreach ($snapshot in $snapshots) {
    if ($snapshot.id -notmatch '^[0-9a-f]{64}$' -or !$snapshot.time) { throw 'Invalid snapshot record' }
  }
  foreach ($set in ($snapshots | Group-Object { "$($_.hostname)|$(@($_.tags | Sort-Object) -join ',')" })) {
    $set.Group | Sort-Object { ([datetimeoffset]$_.time).UtcDateTime } -Descending | Select-Object -Skip $keep |
      Where-Object { ([datetimeoffset]$_.time).UtcDateTime -lt $cut } | ForEach-Object { $_.id }
  }
}
