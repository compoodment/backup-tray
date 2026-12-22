# Finds, checks and starts new versions. tray.ps1 loads these functions. The slow parts run in a second, hidden
# tray.ps1 (-FindUpdate, -PrepareUpdate), so the icon keeps working. Installing: see installed-version.ps1.
$appVersion = [IO.File]::ReadAllText("$PSScriptRoot\version.txt").Trim()
$updateKey = "$PSScriptRoot\update-key.xml"
$versionPattern = '^\d{1,4}(\.\d{1,4}){2}\z'
$safeEntry = '^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*(/[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*)*\z'
$downloadLimit = 20MB
$testMinutes = 5
$update = @{phase=''; offer=$null; day=''; waiting=$false}

function Test-UpdateKey { [IO.File]::ReadAllText($updateKey).TrimStart().StartsWith('<RSAKeyValue>') }
function Test-Signature([byte[]]$package,[byte[]]$signature) {
  if (!(Test-UpdateKey)) { throw 'No update key in this version' }
  $rsa = [Security.Cryptography.RSACryptoServiceProvider]::new()
  try {
    $rsa.PersistKeyInCsp = $false
    $rsa.FromXmlString([IO.File]::ReadAllText($updateKey))
    if ($rsa.KeySize -lt 3072) { throw 'The update key is too short' }
    return $rsa.VerifyData($package,'SHA256',$signature)
  } finally { $rsa.Dispose() }
}
function Get-Download($url) {
  [Net.ServicePointManager]::SecurityProtocol = 'Tls12'
  $request = [Net.WebRequest]::CreateHttp($url)
  $request.UserAgent = 'backup-tray'
  $request.Timeout = $request.ReadWriteTimeout = 30000
  $response = $request.GetResponse()
  try {
    $stream = $response.GetResponseStream()
    $memory = [IO.MemoryStream]::new()
    $buffer = [byte[]]::new(64KB)
    while (($count = $stream.Read($buffer,0,$buffer.Length)) -gt 0) {
      $memory.Write($buffer,0,$count)
      if ($memory.Length -gt $downloadLimit) { throw 'The download is too large' }
    }
    return ,$memory.ToArray()
  } finally { $response.Dispose() }
}
function Find-Update {
  $release = $utf8.GetString((Get-Download "https://api.github.com/repos/$($config.updates.repository)/releases/latest")) | ConvertFrom-Json
  $found = "$($release.tag_name)" -creplace '^v',''
  if ($found -match $versionPattern -and [version]$found -gt [version]$appVersion) { $found }
}

function Write-Flushed($path,[byte[]]$bytes) {
  $file = [IO.File]::Open($path,'CreateNew')
  try { $file.Write($bytes,0,$bytes.Length); $file.Flush($true) } finally { $file.Dispose() }
}
function Expand-Release([byte[]]$package,$new,$target) {
  Add-Type -AssemblyName System.IO.Compression
  $zip = [IO.Compression.ZipArchive]::new([IO.MemoryStream]::new($package))
  try {
    $inside = [IO.StreamReader]::new($zip.GetEntry('src/version.txt').Open()).ReadToEnd().Trim()
    if ($inside -cne $new) { throw "Expected version $new, found $inside" }
    foreach ($entry in $zip.Entries) {
      if ($entry.FullName -notmatch $safeEntry) { throw "Unsafe path in the update: $($entry.FullName)" }
      $path = [IO.Path]::GetFullPath("$target\$($entry.FullName)")
      if (!$path.StartsWith("$target\",'OrdinalIgnoreCase')) { throw "Unsafe path in the update: $($entry.FullName)" }
      [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
      $content = [IO.MemoryStream]::new()
      $source = $entry.Open()
      try { $source.CopyTo($content) } finally { $source.Dispose() }
      Write-Flushed $path $content.ToArray()
    }
  } finally { $zip.Dispose() }
}
function New-PrivateFolder {
  $rules = [Security.AccessControl.DirectorySecurity]::new()
  $rules.SetAccessRuleProtection($true,$false)
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
  $rules.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($me,'FullControl','ContainerInherit, ObjectInherit','None','Allow'))
  $path = [IO.Path]::GetFullPath("$([IO.Path]::GetTempPath())backup-update-$([guid]::NewGuid())")
  [void][IO.Directory]::CreateDirectory($path,$rules)
  return $path
}
function Start-Hidden($arguments,[switch]$Capture) {
  $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME\powershell.exe","-NoProfile -ExecutionPolicy RemoteSigned -STA -File $arguments")
  $info.UseShellExecute = $false
  $info.CreateNoWindow = $true
  $info.RedirectStandardOutput = $Capture
  $process = [Diagnostics.Process]::Start($info)
  $reply = if ($Capture) { $process.StandardOutput.ReadToEndAsync() }
  return @{Process=$process; Reply=$reply}
}
function Test-Release($folder) {
  $job = Start-Hidden "`"$folder\src\tray.ps1`" -SelfTest" -Capture
  if (!$job.Process.WaitForExit($testMinutes * 60000)) { $job.Process.Kill(); throw 'The self-test took too long' }
  if ($job.Process.ExitCode -or $job.Reply.Result -notmatch '(?m)^PASS ') { throw "The self-test failed: $($job.Reply.Result)" }
}
# Puts a checked version ready beside the one in use. $updateStep names the part that failed.
function Save-Update($new) {
  $script:updateStep = 'install'
  if ($config.volumeSnapshot) { throw 'No updates with volumeSnapshot: that backup has administrator rights' }
  $script:updateStep = 'folder'
  $versionsFolder = "$AppRoot\versions"
  [void][IO.Directory]::CreateDirectory($versionsFolder)
  [IO.File]::Create("$versionsFolder\$([guid]::NewGuid()).tmp",1,'DeleteOnClose').Dispose()
  $script:updateStep = 'download'
  $url = "https://github.com/$($config.updates.repository)/releases/download/v$new/backup-tray-$new.zip"
  # Checked and unpacked from memory: no other program can change it in between.
  $package = Get-Download $url
  $signature = Get-Download "$url.sig"
  $script:updateStep = 'check'
  if (!(Test-Signature $package $signature)) { throw 'The signature is wrong' }
  $inUse = & "$AppRoot\installed-version.ps1"
  $newest = if ($inUse) { Split-Path (Split-Path $inUse) -Leaf } else { $appVersion }
  if ([version]$new -le [version]$appVersion -or [version]$new -lt [version]$newest) { throw "Version $new is not newer" }
  $folder = New-PrivateFolder
  try {
    Expand-Release $package $new $folder
    $script:updateStep = 'test'
    Test-Release $folder
  } finally { try { [IO.Directory]::Delete($folder,$true) } catch { Write-Err "Update folder: $_" } }
  $script:updateStep = 'install'
  $target = "$versionsFolder\$new"
  # An earlier try that never counted may be damaged. Renaming takes it away in one step, the loop deletes it.
  if ([IO.Directory]::Exists($target) -and ![IO.File]::Exists("$target\confirmed.txt")) {
    [IO.Directory]::Move($target,"$target.$([guid]::NewGuid())")
  }
  foreach ($old in [IO.Directory]::GetDirectories($versionsFolder)) {
    $name = [IO.Path]::GetFileName($old)
    if ($name -match '^\d+\.\d+\.\d+' -and $name -notin $new,$appVersion,$newest) { [IO.Directory]::Delete($old,$true) }
  }
  if (![IO.Directory]::Exists($target)) {
    $partial = "$target.$([guid]::NewGuid())"
    Expand-Release $package $new $partial
    [IO.Directory]::Move($partial,$target)
  }
}

# In the tray
function Start-UpdateJob($phase,$arguments,$minutes) {
  $update.job = Start-Hidden "`"$PSScriptRoot\tray.ps1`" -AppRoot `"$AppRoot`" $arguments" -Capture
  $update.deadline = (Get-Date).AddMinutes($minutes)
  $update.phase = $phase
}
function Save-UpdateDay {
  try { Save-Text "$AppRoot\update-check.txt" "$($update.day) $($update.offer)" } catch { Write-Err "Update check: $_" }
}
function Start-UpdateCheck {
  $today = (Get-Date).ToString('yyyy-MM-dd')
  if ($update.phase -or $update.day -eq $today) { return }
  if (!$update.day) {
    $day,$found = "$(Read-Text "$AppRoot\update-check.txt")" -split ' '
    $update.day = $day
    if ($found -match $versionPattern -and [version]$found -gt [version]$appVersion) { $update.offer = $found }
    if ($day -eq $today) { return }
  }
  $update.day = $today
  Save-UpdateDay
  Start-UpdateJob 'find' '-FindUpdate' 3
}
function Request-Update {
  if ($update.phase -or !$update.offer) { return }
  if ((Get-Status).Busy) {
    $update.waiting = $true
    Show-RequestMessage $W.UpdateBusy $W.UpdateTitle
    return
  }
  $update.waiting = $false
  try { Start-UpdateJob 'prepare' "-PrepareUpdate $($update.offer)" 15 } catch { Stop-Update 'install' $_; return }
  Show-Balloon ($W.Updating -f $update.offer) $W.UpdateWait
}
function Stop-Update($step,$detail) {
  $update.phase = ''
  Write-Err "Update to $($update.offer), ${step}: $detail"
  $reason = switch ($step) { 'folder' { $W.UpdateFolder } 'download' { $W.UpdateDownload } 'check' { $W.UpdateCheck } default { $W.UpdateBroken } }
  Show-RequestMessage $reason $W.UpdateFailed
}
# The old tray steps aside, but the update only counts once the new tray says that it works.
function Start-NewTray {
  $update.phase = 'start'
  $name = "Local\BackupTray-$([guid]::NewGuid())"
  $update.ready = [Threading.EventWaitHandle]::new($false,'ManualReset',$name)
  $update.job = $null
  $update.deadline = (Get-Date).AddMinutes(1)
  Suspend-Tray
  $update.job = Start-Hidden "`"$AppRoot\versions\$($update.offer)\src\tray.ps1`" -AppRoot `"$AppRoot`" -ReadyEvent $name"
}
function Undo-NewTray($detail) {
  $process = $update.job.Process
  if ($process -and !$process.HasExited) { $process.Kill(); $process.WaitForExit() }
  Resume-Tray
  Stop-Update 'start' $detail
}
function Step-Update {
  if (!$update.phase) { return }
  $process = $update.job.Process
  if ($update.phase -eq 'start') {
    try {
      if ($update.ready.WaitOne(0)) {
        [IO.File]::Create("$AppRoot\versions\$($update.offer)\confirmed.txt").Dispose()
        Exit-Tray
      } elseif ($process.HasExited -or (Get-Date) -gt $update.deadline) { throw 'The new version did not start' }
    } catch { Undo-NewTray $_ }
    return
  }
  if (!$process.HasExited) {
    if ((Get-Date) -lt $update.deadline) { return }
    $process.Kill()
    $process.WaitForExit()
  }
  $phase = $update.phase
  $update.phase = ''
  $reply = if ($update.job.Reply.Wait(5000)) { $update.job.Reply.Result.Trim() } else { '' }
  if ($phase -eq 'find') {
    # No internet or no answer: keep an earlier offer and try again tomorrow.
    if ($process.ExitCode) { Write-Err "Update check: $reply"; return }
    $update.offer = if ($reply -match $versionPattern) { $reply }
    Save-UpdateDay
  } elseif ($process.ExitCode -or $reply -cne 'ready') {
    $step,$detail = $reply -split '\r?\n',2
    Stop-Update $step $detail
  } else {
    try { Start-NewTray } catch { Undo-NewTray $_ }
  }
}
# Runs with every status refresh
function Show-Update($s) {
  if ($ReadyEvent) {
    if (!$update.confirmed) {
      if ($s.State -eq 'unavailable') { return }
      $update.confirmed = $true
      $ready = [Threading.EventWaitHandle]::OpenExisting($ReadyEvent)
      [void]$ready.Set()
      $ready.Dispose()
    } elseif ([IO.File]::Exists("$AppRoot\versions\$appVersion\confirmed.txt")) {
      $script:ReadyEvent = ''
      Show-Balloon $W.UpdateDone ($W.UpdateDoneText -f $appVersion)
    }
    return
  }
  if (!$config.updates.check -or $config.volumeSnapshot -or !(Test-UpdateKey)) { return }
  Start-UpdateCheck
  if (!$update.offer -or $update.phase -in 'prepare','start') { return }
  Send-Reminder "update $($update.offer)" $W.UpdateTitle $W.UpdateText
  if ($update.waiting -and !$s.Busy) {
    $update.waiting = $false
    Show-Balloon $W.UpdateAgain $W.UpdateText
  }
}
