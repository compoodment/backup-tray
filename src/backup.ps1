param([switch]$Force, [string]$AppRoot)
$ErrorActionPreference = 'Stop'
if (!$AppRoot) {
  $installed = & "$PSScriptRoot\installed-version.ps1"
  if ($installed) { & "$installed\backup.ps1" @PSBoundParameters -AppRoot $PSScriptRoot; exit $LASTEXITCODE }
  $AppRoot = $PSScriptRoot
}
. "$PSScriptRoot\backup-common.ps1"
$dir = $base
$statusPath = "$base\$logsName\$statusName"
$restic = "$base\restic.exe"
$alternate = $config.probe.alternateRepository
$box = $config.probe.host
$lud = if ($config.gameBackup) { [Environment]::ExpandEnvironmentVariables($config.gameBackup) }
$sftp = "$env:SystemRoot\System32\OpenSSH\sftp.exe"
$env:RESTIC_REPOSITORY = $repo
$env:RESTIC_PACK_SIZE = '64'
$resolved = "$base\state\include-now.txt"
$forgetFile = "$base\state\last-forget.txt"
$history = "$base\$historyName"
$gameMinutes = 15
$waitMinutes = 10
$primaryPort = $config.probe.port
$alternatePort = $config.probe.alternatePort
$retrySeconds = 15
$probeTimeout = 5000
$forgetDays = 6.5
$maxDays = 176
$keepNewest = 5
# keep-last guards against a wrong PC clock: the other rules count from the newest snapshot.
$retention = '--keep-last',"$keepNewest",'--keep-within-daily','14d','--keep-within-weekly','2m','--keep-within-monthly','6m','--prune'
$transport = @()
if ($repo -like 'sftp:*') { $transport = '-o','sftp.connections=4' }
$connection = $transport + @('--retry-lock','10m')
$group = '--host',$deviceTag,'--tag',$deviceTag,'--group-by','host,tags'
$linux = '-d',$config.wsl.distribution,'-u',$config.wsl.user,'-e'
$linuxHome = $config.wsl.source
$linuxRestic = $config.wsl.restic
$linuxBase = $config.wsl.dataDirectory
$linuxOptions = '--tag','wsl','--one-file-system','--exclude-caches','--exclude-file',"$linuxBase/exclude-wsl.txt"
$windowsOptions = '--tag','windows','--exclude-caches','--files-from-verbatim',$resolved
if ($config.volumeSnapshot) { $windowsOptions += '--use-fs-snapshot' }
if ($config.excludeFile) { $windowsOptions += '--iexclude-file',"$base\$($config.excludeFile)" }
$empty = "$base\state\empty.txt"; $out = "$base\state\ludusavi-last.json"; $err = "$base\state\ludusavi-last.err"
function Ludusavi {
  # Returns a line for the log; never throws, so the restic sets below always run.
  try {
    if (-not (Test-Path -LiteralPath $lud)) { return 'not installed, skipped' }
    Require-Tool $lud @('--version')
    [IO.File]::WriteAllText($empty, '')
    $s0 = Get-Date
    # stdin from an empty file: when stdin is not a console, ludusavi reads game names from it and would wait forever
    $global:LASTEXITCODE = $null
    $p = Start-Process -FilePath $lud -ArgumentList @('backup', '--force', '--api') -NoNewWindow -PassThru `
                       -RedirectStandardInput $empty -RedirectStandardOutput $out -RedirectStandardError $err
    $null = $p.Handle                          # keeps the exit code readable after the process ends
    if (-not $p.WaitForExit($gameMinutes * 60 * 1000)) {
      $p.Kill()
      return "timed out after $gameMinutes min, stopped; restic goes on with the copies already there"
    }
    $code = $p.ExitCode
    Get-Content -LiteralPath $err -Tail 20 |
      Where-Object { $_.Trim() } | ForEach-Object { Log "ludusavi stderr: $_" }
    $secs = [int]((Get-Date) - $s0).TotalSeconds
    try {
      $o = (Get-Content -LiteralPath $out -Raw | ConvertFrom-Json).overall
      $c = $o.changedGames
      return ('exit {0}, {1} games, {2:N0} MB (new {3}, changed {4}, same {5}), {6} s' -f
              $code, $o.totalGames, ($o.processedBytes / 1e6), $c.new, $c.different, $c.same, $secs)
    } catch { return "exit $code, $secs s (no summary readable)" }
  } catch { return "failed: $($_.Exception.Message)" }
}
function WaitForBox([int]$minutes = $waitMinutes) {
  $s0 = Get-Date; $n = 0
  while ($true) {
    Confirm-Continue
    $c = New-Object System.Net.Sockets.TcpClient
    try {
      if ($c.ConnectAsync($box, $primaryPort).Wait($probeTimeout)) { $why = '' } else { $why = 'no answer in 5 s' }
    } catch {
      $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
      $why = $e.Message
    } finally { $c.Dispose() }
    $secs = [int]((Get-Date) - $s0).TotalSeconds
    if ($why -and $n -ge 2) {
      $c2 = New-Object System.Net.Sockets.TcpClient; $alternateReady = $false
      try { $alternateReady = $c2.ConnectAsync($box, $alternatePort).Wait($probeTimeout) } catch { Log "Alternate port: $_" } finally { $c2.Dispose() }
      if ($alternateReady) { Log "storage box: port $primaryPort blocked, port $alternatePort answers (after $secs s)"; return $false }
    }
    if (-not $why) {
      if ($n) { Log "storage box: reachable after $secs s" }
      return $true
    }
    if ($secs -ge $minutes * 60) {
      Log "storage box: still not reachable on port $primaryPort after $secs s ($why)"
      return $false
    }
    $n++
    Log "storage box: not reachable on port $primaryPort ($why), wait $n, trying again in $retrySeconds s"
    Start-Sleep -Seconds $retrySeconds
  }
}


# Both ports support SFTP. Count only the encrypted files in this repository's
# data directories. Neither other accounts nor provider snapshots are visible.
function Measure-RepositoryUsage {
  if ($repo -notmatch '^sftp:([^:]+):\.$') {
    $stats = Invoke-Tool $restic (@('stats','--mode','raw-data','--json') + $repositoryOptions) -Capture
    if ($code -ne 0) { throw "Reading repository size failed ($code)" }
    $bytes = ($stats -join ' ' | ConvertFrom-Json).total_size
    if ($null -eq $bytes) { throw 'Repository size missing' }
    Save-Text "$dir\$usageName" "$bytes $((Get-Date).ToString('o'))"
    return
  }
  $target = $Matches[1]
  $bytes = 0L
  $global:LASTEXITCODE = $null
  $ErrorActionPreference = 'Continue'
  0..255 | ForEach-Object { 'ls -ln data/{0:x2}' -f $_ } |
    & $sftp -q -oBatchMode=yes -oConnectTimeout=10 -oServerAliveInterval=15 -b - $target 2>&1 |
    ForEach-Object {
      $ErrorActionPreference = 'Stop'
      if ($_ -isnot [string]) { Log "SFTP measurement: $_" }
      else { $bytes += Get-PackBytes $_ }
      $ErrorActionPreference = 'Continue'
    }
  $ErrorActionPreference = 'Stop'
  if ($global:LASTEXITCODE -ne 0 -or $bytes -le 0) { throw "SFTP measurement failed ($global:LASTEXITCODE)" }
  Save-Text "$dir\$usageName" "$bytes $((Get-Date).ToString('o'))"
}

function Write-Completion($outcome) {
  $end = Get-Date
  $culture = [Globalization.CultureInfo]::InvariantCulture
  $games = $games -replace '[\r\n]+',' '
  $minutes = ($end - $now).TotalMinutes.ToString('0',$culture)
  Add-VerifiedLine $log "$($end.ToString('yyyy-MM-dd HH:mm:ss',$culture)) ---- done in $minutes min: ludusavi: $games; $outcome"
}

# 3. Once a week: thin out by the retention and prune
function Update-Retention {
  $last = Read-Text $forgetFile
  if (!$last) { Save-Text $forgetFile (Get-Date).ToString('o'); return }
  if (((Get-Date) - [datetime]::Parse($last)).TotalDays -lt $forgetDays) { return }
  $cut = (Get-Date).ToUniversalTime().AddDays(-$maxDays)
  $list = Invoke-Tool $restic (@('snapshots','--json','--no-lock','--host',$deviceTag,'--tag',$deviceTag) + $transport) -Capture
  if ($code -ne 0) { throw "Listing snapshots failed ($code)" }
  $raw = $list -join ' '
  if ($raw -notmatch '^\s*\[') { throw 'Expected snapshot array' }
  # In Windows PowerShell, ConvertFrom-Json emits the array as a single pipeline object.
  $snapshots = $raw | ConvertFrom-Json
  $old = @(Get-ExpiredSnapshots $snapshots $cut $keepNewest)
  Log "Removing $($old.Count) snapshots older than $maxDays days"
  if ($old.Count) { Require-Tool $restic (@('forget') + $old + $connection) }
  Require-Tool $restic (@('forget') + $group + $retention + $connection)
  Save-Text $forgetFile (Get-Date).ToString('o')
}

. "$PSScriptRoot\backup-steps.ps1"

[Console]::OutputEncoding = $utf8
[void][IO.Directory]::CreateDirectory("$dir\$logsName")
[void][IO.Directory]::CreateDirectory("$dir\state")
$lock = Open-BackupLock $dir
if (!$lock) { exit 0 }
$run = $null
$outcome = 'FAILED'
try {
  $previous = Read-Text $statusPath | ConvertFrom-Json
  $now = Get-Date
  $initialCheckpoint = $previous.checkpoint
  if ($isCloud -and !$previous) { $initialCheckpoint = Read-Text "$base\$checkpointName" }
  if (!$Force -and !(Test-BackupDue $now $initialCheckpoint $previous.state)) { exit 0 }
  Start-Record $initialCheckpoint
  $run.result.missing = 0
  $run.result.summaries = 0
  # restic and wsl inherit it
  try { (Get-Process -Id $PID).PriorityClass = 'BelowNormal' } catch { Log "Priority: $_" }
  $currentSkips = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  $repositoryOptions = @(Get-RepositoryOptions)
  if ($config.noPassword) {
    $env:RESTIC_PASSWORD_FILE = $null
    $connection += $repositoryOptions
    $transport += $repositoryOptions
  } else {
    $env:RESTIC_PASSWORD_FILE = "$base\password.txt"
    $linuxOptions += '--password-file',"$linuxBase/password.txt"
  }
  Invoke-AwakeBackup
  if ($intervalHours) { Finish-Record 'ok' $run.started }
  else { Finish-Record 'ok' -Daily }
  $outcome = 'ok'
} catch [OperationCanceledException] {
  $outcome = 'stopped'
  Finish-Record 'stopped'
  exit 0
} catch {
  if ($run) {
    $failure = $_
    if (!$run.result.reason) { $run.result.reason = Get-FailureKind $failure.Exception.Message }
    try { Finish-Record 'failed' }
    finally {
      Log "Backup failed: $failure"
      Add-VerifiedLine $history "$stamp FAILED"
    }
  }
  throw
} finally {
  try {
    if ($run -and !$isCloud) { Write-Completion $outcome }
  } catch {
    # Never append a second completion if verification of the first one failed.
    if ($outcome -eq 'ok') {
      Finish-Record 'failed'
      Add-VerifiedLine $history "$stamp FAILED"
    }
    throw
  } finally { $lock.Dispose() }
}
exit 0
