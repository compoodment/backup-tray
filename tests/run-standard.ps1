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
  foreach ($folder in $stage,$work) {
    New-Item -ItemType Directory -Path $folder | Out-Null
    $rights = if ($folder -eq $stage) { 'RX' } else { 'F' }
    icacls.exe $folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "*$($local.SID):(OI)(CI)$rights" | Out-Null
    if ($LASTEXITCODE) { throw "Cannot protect $folder ($LASTEXITCODE)" }
  }
  $packages = "$stage\Microsoft\WinGet\Packages"
  [void][IO.Directory]::CreateDirectory($packages)
  Copy-Item "$env:RUNNER_TEMP\rclone\rclone-v1.70.3-windows-amd64\rclone.exe" $packages
  Copy-Item "$env:RUNNER_TEMP\restic\restic_0.18.0_windows_amd64.exe" "$packages\restic.exe"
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
  $principal = New-ScheduledTaskPrincipal -UserId $account -LogonType S4U -RunLevel Limited
  foreach ($name in "Hourly-$id","Manual-$id") {
    $params = @{TaskName=$name; Principal=$principal}
    $line = "-NoProfile -File `"$work\tasks\backup.ps1`""
    if ($name -like 'Hourly-*') {
      $params.Trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).Date.AddDays(1) -RepetitionInterval (New-TimeSpan -Hours 1)
    } else { $line += ' -Force' }
    $params.Action = New-ScheduledTaskAction -Execute "$PSHOME\powershell.exe" -Argument $line
    Register-ScheduledTask @params | Out-Null
    $registered += $name
    $scheduler.GetFolder('\').GetTask($name).SetSecurityDescriptor("D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$($local.SID))",0)
  }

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
