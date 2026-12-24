# Elevated setup on a disposable Windows runner. Only the two limited tasks
# and the test process run as the new account.
param([switch]$IKnowThisIsATestPc)
$ErrorActionPreference = 'Stop'
if (!$IKnowThisIsATestPc -or !$env:RUNNER_TEMP) { throw 'Use only on a disposable test PC with RUNNER_TEMP set' }
$id = [guid]::NewGuid()
$user = 'backup' + $id.ToString('N').Substring(0,10)
$account = "$env:COMPUTERNAME\$user"
$stage = "$env:SystemDrive\tools-$id"
$work = "$env:SystemDrive\backup-$id"
$registered = @()
$secret = ConvertTo-SecureString ('Aa1!' + [guid]::NewGuid().ToString('N')) -AsPlainText -Force
$local = New-LocalUser -Name $user -Password $secret
try {
  if ($local.SID -notin (Get-LocalGroupMember -SID 'S-1-5-32-545').SID) {
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $local
  }
  # Performance Log Users may log on as a batch job, which an S4U task needs.
  # Besides that it's for performance logging; it can't read past file permissions.
  Add-LocalGroupMember -SID 'S-1-5-32-559' -Member $local
  foreach ($folder in $stage,$work) {
    New-Item -ItemType Directory -Path $folder | Out-Null
    $rights = if ($folder -eq $stage) { 'RX' } else { 'F' }
    icacls.exe $folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "*$($local.SID):(OI)(CI)$rights" | Out-Null
    if ($LASTEXITCODE) { throw "Cannot protect $folder ($LASTEXITCODE)" }
  }
  $packages = "$stage\Microsoft\WinGet\Packages"
  [void][IO.Directory]::CreateDirectory($packages)
  Copy-Item "$env:RUNNER_TEMP\rclone\rclone-v1.76.1-windows-amd64\rclone.exe" $packages
  Copy-Item "$env:RUNNER_TEMP\restic\restic_0.20.0_windows_amd64.exe" "$packages\restic.exe"
  Copy-Item "$env:RUNNER_TEMP\restic-snapshot\restic_0.19.1_windows_amd64.exe" "$stage\restic-snapshot.exe"
  Copy-Item "$env:RUNNER_TEMP\previous" $stage -Recurse
  # Stage only release inputs and the test, without checkout credentials.
  $files = git ls-files -- src examples README.md CHANGELOG.md LICENSE
  if ($LASTEXITCODE) { throw "Cannot list release inputs ($LASTEXITCODE)" }
  $files | Set-Content "$stage\release.txt" -Encoding UTF8
  foreach ($file in $files + 'tests/e2e.ps1') {
    [void][IO.Directory]::CreateDirectory((Split-Path "$stage\$file"))
    Copy-Item -LiteralPath $file -Destination "$stage\$file"
  }

  $scheduler = New-Object -ComObject Schedule.Service
  $scheduler.Connect()
  # Windows wants the account's password to register a task for somebody else.
  # The logon type stays S4U, so the task itself stores no password.
  $rights = "D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$($local.SID))"
  $plain = [Net.NetworkCredential]::new('',$secret).Password
  try {
    foreach ($name in "Hourly-$id","Manual-$id") {
      $task = $scheduler.NewTask(0)
      $task.Principal.UserId = $account
      $task.Principal.LogonType = 2 # S4U
      $task.Principal.RunLevel = 0  # Limited
      $action = $task.Actions.Create(0)
      $action.Path = "$PSHOME\powershell.exe"
      $action.Arguments = "-NoProfile -File `"$work\tasks\backup.ps1`""
      if ($name -like 'Hourly-*') {
        $trigger = $task.Triggers.Create(1) # Once, then every hour
        $trigger.StartBoundary = (Get-Date).Date.AddDays(1).ToString('s')
        $trigger.Repetition.Interval = 'PT1H'
      } else { $action.Arguments += ' -Force' }
      [void]$scheduler.GetFolder('\').RegisterTaskDefinition($name,$task,2,$account,$plain,2,$rights)
      $registered += $name
    }
  } finally { $plain = $null }

  # Leave EnvironmentVariables untouched so Windows builds the logon environment.
  $start = [Diagnostics.ProcessStartInfo]::new("$PSHOME\powershell.exe","-NoProfile -ExecutionPolicy RemoteSigned -File $stage\tests\e2e.ps1 -IKnowThisIsATestPc -Id $id")
  $start.WorkingDirectory = $stage
  $start.UseShellExecute = $false
  $start.UserName = $user
  $start.Domain = $env:COMPUTERNAME
  $start.Password = $secret
  $start.LoadUserProfile = $true
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  $child = [Diagnostics.Process]::Start($start)
  $errors = $child.StandardError.ReadToEndAsync()
  $child.StandardOutput.ReadToEnd() | Tee-Object "$env:RUNNER_TEMP\e2e.log"
  $child.WaitForExit()
  if ($errors.Result) {
    $errors.Result | Add-Content "$env:RUNNER_TEMP\e2e.log"
    Write-Output $errors.Result
  }
  exit $child.ExitCode
} finally {
  foreach ($name in $registered) { Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction Continue }
  Remove-LocalUser -SID $local.SID
  $secret.Dispose()
}
