# An update never changes a program file that is in use. Each one stands complete in versions\<version> and counts
# from the moment confirmed.txt appears in it, so every start runs one whole version. This prints the scripts folder
# of the newest confirmed update, or nothing if the files beside this script are newer.
$newest = [version][IO.File]::ReadAllText("$PSScriptRoot\version.txt").Trim()
$scripts = $null
if ([IO.Directory]::Exists("$PSScriptRoot\versions")) {
  foreach ($folder in [IO.Directory]::GetDirectories("$PSScriptRoot\versions")) {
    $name = [IO.Path]::GetFileName($folder)
    if ($name -match '^\d{1,4}(\.\d{1,4}){2}\z' -and [IO.File]::Exists("$folder\confirmed.txt") -and [version]$name -gt $newest) {
      $newest = [version]$name
      $scripts = "$folder\src"
    }
  }
}
$scripts
