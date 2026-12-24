param(
  [Parameter(Mandatory)][string]$Source,
  [Parameter(Mandatory)][string]$Destination
)
$ErrorActionPreference = 'Stop'
if ($Source -notmatch '^[\w .]+:' -or $Destination -notmatch '^[\w .]+:' -or $Source -eq $Destination) {
  throw 'Choose separate rclone paths for migration'
}
. "$PSScriptRoot\backup-steps.ps1"
$limits = @(Get-CopyLimits $null)
& rclone.exe copy $Source $Destination --ignore-existing @limits
if ($LASTEXITCODE -ne 0) { throw "Migration copy failed ($LASTEXITCODE)" }
& rclone.exe check $Source $Destination --one-way --download @limits
if ($LASTEXITCODE -ne 0) { throw "Migration verification failed ($LASTEXITCODE). Review differences before proceeding." }
