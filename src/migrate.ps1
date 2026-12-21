param(
  [Parameter(Mandatory)][string]$Source,
  [Parameter(Mandatory)][string]$Destination
)
$ErrorActionPreference = 'Stop'
if ($Source -notmatch '^[\w .]+:' -or $Destination -notmatch '^[\w .]+:' -or $Source -eq $Destination) {
  throw 'Choose separate rclone paths for migration'
}
& rclone.exe copy $Source $Destination --ignore-existing
if ($LASTEXITCODE -ne 0) { throw "Migration copy failed ($LASTEXITCODE)" }
& rclone.exe check $Source $Destination --one-way --download
if ($LASTEXITCODE -ne 0) { throw "Migration verification failed ($LASTEXITCODE). Review differences before proceeding." }
