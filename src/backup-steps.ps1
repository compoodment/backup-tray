# A remote without common hashes can silently compare only lengths. Remember
# source hashes and force changed paths even when their dates did not move.
function Invoke-ContentCopy($job,$options,$inventory) {
  $list = @('lsjson',$job.src,'--recursive','--files-only','--hash')
  if ($job.local) { $list += '--hash-type','MD5' }
  $json = (Invoke-Tool $rc ($list + $job.filter) -Capture) -join "`n"
  if ($code -ne 0 -or $json -notmatch '^\s*\[') { throw "Listing hashes failed for $($job.name) ($code)" }
  $old = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $prior = Read-Text $inventory
  if ($prior) {
    foreach ($item in ($prior | ConvertFrom-Json)) {
      $old.Add($item.Path,($item.Hashes | ConvertTo-Json -Compress))
    }
  }
  $changed = [Collections.Generic.List[string]]::new()
  foreach ($item in ($json | ConvertFrom-Json)) {
    if (!$item.Path -or $item.Path -match '[\r\n]') { throw 'Invalid inventory path' }
    $hashes = $item.Hashes | ConvertTo-Json -Compress
    if (!$item.Hashes -or !($item.Hashes.PSObject.Properties.Value -join '') -or $old[$item.Path] -cne $hashes) {
      $changed.Add($item.Path)
    }
  }
  # Invalidate before any writes. A failed transfer followed by a source
  # rollback must not appear unchanged on retry.
  Save-Text $inventory '[]'
  if ($changed.Count) {
    $pathsFile = "$inventory.paths"
    Save-Text $pathsFile ($changed -join "`n")
    # The listing already applied exclusions. rclone forbids mixing filters.
    Invoke-Tool $rc ($options + @('--ignore-times','--files-from-raw',$pathsFile))
    if ($code -ne 0) { throw "Copy failed for $($job.name) ($code)" }
  }
  # Also restore missing files and create empty folders.
  Invoke-Tool $rc ($options + $job.filter)
  if ($code -eq 0) { Save-Text $inventory $json }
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
    Invoke-ContentCopy $job $options "$dir\state\$id.json"
    $run.result[$kind] = $code
    if ($code -ne 0) { throw "Copy failed for $($job.name) ($code)" }
    if ($job.local) { $paths += $job.src } else { $online = $job }
  }
  if (!$paths.Count) { throw 'No included paths available' }
  Set-Phase 'snapshot'
  Invoke-Tool $restic (@('backup','--json','--host',$deviceTag,'--exclude-caches','--') + $paths) -Summary
  $run.result.restic = $code
  if ($code -ne 0) { throw "Snapshot failed ($code)" }
  if ($run.result.summaries -ne 1) { throw 'Missing backup summary' }
  Invoke-WeeklyCheck $online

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
  Invoke-Tool $restic (@('backup','--json') + $group + $windowsOptions + $connection) -Summary
  $windowsSummaries = $run.result.summaries
  $run.result.windows = $code
  Log "Windows exit $code"
  # 2. The WSL home, by the Linux restic inside WSL (native file system, Linux owners and modes kept)
  if ($config.wsl) {
    Set-Phase 'wsl'
    Require-Tool $wsl ($linux + @($linuxRestic,'version'))
    $command = @('env',"RESTIC_PROGRESS_FPS=$progressFps",'RESTIC_PACK_SIZE=64',$linuxRestic,'-r',$repo,'backup','--json')
    Invoke-Tool $wsl ($linux + $command + $group + $linuxOptions + $connection + $linuxHome) -Summary
    $run.result.wsl = $code
    Log "WSL exit $code"
  }
  # Exit codes of restic: 0 fine, 3 = snapshot made but some files could not be read, anything else failed.
  if ($run.result.windows -ne 0 -or $code -ne 0 -or $run.result.missing) {
    throw 'One or more backup sets incomplete, skipping retention'
  }
  if ($windowsSummaries -ne 1 -or $run.result.summaries -ne (1 + [int][bool]$config.wsl)) { throw 'Missing backup summary' }
  Set-Phase 'finishing'
  if ($config.weeklyRetention) { Update-Retention }
  Add-VerifiedLine $history "$stamp OK"
  try { Measure-RepositoryUsage } catch { Log "Repository storage usage unavailable: $_" }
}

function Invoke-WeeklyCheck($job) {
  $path = "$dir\$logsName\$checkName"
  $saved = Read-Text $path
  $last = if ($saved) { $saved | ConvertFrom-Json }
  if ($last.result -eq 'OK' -and $last.source -ceq $job.src -and $last.destination -ceq $job.dst -and
      ([datetime]$last.when).AddDays(7) -gt $now) { return }
  Set-Phase 'verify'
  $report = "$dir\$logsName\$stamp"
  $options = @('check',$job.src,$job.dst,'--one-way','--download','--use-json-log','--stats','2s','--log-level','INFO',
               '--differ',"$report.differences",'--missing-on-dst',"$report.missing")
  Invoke-Tool $rc ($options + $job.filter)
  $result = 'OK'
  if ($code -ne 0) {
    $result = 'NOT CHECKED'
    if ((Read-Text "$report.differences") -or (Read-Text "$report.missing")) {
      $result = 'DIFFERENCES'
      $run.result.reason = 'differences'
    }
  }
  $check = @{when=$now.ToString('o'); result=$result; source=$job.src; destination=$job.dst}
  Save-Text $path ($check | ConvertTo-Json -Compress)
  if ($code -ne 0) { throw "Online verification failed ($code): $result" }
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
