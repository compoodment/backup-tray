# Windows PowerShell 5.1. Use -Demo to preview or -Check to print a status snapshot.
param([switch]$SelfTest, [switch]$Demo, [switch]$Check, [string]$LogDir = '',
  [string]$AppRoot, [switch]$FindUpdate, [string]$PrepareUpdate, [string]$ReadyEvent, [string]$ExportIcons, [string]$ExportPanel)
# The icon runs in a hidden console: a progress bar (CIM, scheduled-task cmdlets) has no screen to draw on and throws.
$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Stop'
function C([int]$r, [int]$g, [int]$b) { [System.Drawing.Color]::FromArgb($r, $g, $b) }
function New-Pt([double]$x, [double]$y) { New-Object System.Drawing.PointF([single]$x, [single]$y) }

function New-Box([int]$size, [string]$glyph, [int]$angle, $ink, $blue, $amber, [bool]$marked = $false) {
  $bmp = New-Object System.Drawing.Bitmap($size, $size)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $g.ScaleTransform([single]($size / 24.0), [single]($size / 24.0))
  $w = 2.0; if ($size -ge 24) { $w = 1.6 }
  $pen = New-Object System.Drawing.Pen($ink, [single]$w)
  $pen.LineJoin = 'Round'
  $g.DrawRectangle($pen, [single]2.5, [single]3.0, [single]19.0, [single]5.0)
  $g.DrawLines($pen, [System.Drawing.PointF[]]@((New-Pt 4 8), (New-Pt 4 21), (New-Pt 20 21), (New-Pt 20 8)))
  $pen.Dispose()
  if ($marked) {
    # Clear only the box. Draw the status on top, at its normal size.
    # At 16 px the centre is (12,3), with radii of 3 and 4 whole pixels.
    $radius = if ($size -eq 16) { 4.5 } else { 5.25 }
    $gap = if ($size -eq 16) { 1.5 } else { 1.0 }
    $cy = if ($size -eq 16) { 4.5 } else { 5.25 }
    $outer = $radius + $gap
    $g.SmoothingMode = 'None'
    $g.CompositingMode = 'SourceCopy'
    $g.FillEllipse([Drawing.Brushes]::Transparent, [single](18-$outer), [single]($cy-$outer), [single](2*$outer), [single](2*$outer))
    $g.CompositingMode = 'SourceOver'
    $g.SmoothingMode = 'AntiAlias'
    $disc = New-Object Drawing.SolidBrush($ink)
    $g.FillEllipse($disc, [single](18-$radius), [single]($cy-$radius), [single](2*$radius), [single](2*$radius))
    $disc.Dispose()
    $contrast = if ($ink.GetBrightness() -gt 0.5) { [Drawing.Color]::Black } else { [Drawing.Color]::White }
    $saved = $g.Save()
    $g.TranslateTransform([single]18, [single]$cy)
    $g.ScaleTransform([single]($radius/5.5), [single]($radius/5.5))
    $g.TranslateTransform([single]-18, [single]-5)
    $arrow = New-Object Drawing.Pen($contrast, [single]1.9)
    $arrow.LineJoin = 'Round'
    $g.DrawLines($arrow, [Drawing.PointF[]]@((New-Pt 15 5.5), (New-Pt 18 2.5), (New-Pt 21 5.5)))
    $g.DrawLine($arrow, 18, 3, 18, 8)
    $arrow.Dispose()
    $g.Restore($saved)
  }
  $p = $null
  switch ($glyph) {
    'spin' { $p = New-Object System.Drawing.Pen($blue, [single]2.4); $p.StartCap = 'Round'; $p.EndCap = 'Round'
             $g.DrawArc($p, [single]8.5, [single]11.0, [single]7.0, [single]7.0, [single]$angle, [single]270) }
    'tick' { $p = New-Object System.Drawing.Pen($ink, [single]2.4); $p.StartCap = 'Round'; $p.EndCap = 'Round'; $p.LineJoin = 'Round'
             $g.DrawLines($p, [System.Drawing.PointF[]]@((New-Pt 8.5 14.8), (New-Pt 11 17.3), (New-Pt 15.8 12))) }
    'warn' { $p = New-Object System.Drawing.Pen($amber, [single]2.6); $p.StartCap = 'Round'; $p.EndCap = 'Round'
             $g.DrawLine($p, [single]12, [single]11.0, [single]12, [single]15.2)
             $dotBrush = New-Object System.Drawing.SolidBrush($amber)
             $g.FillEllipse($dotBrush, [single]10.6, [single]16.6, [single]2.8, [single]2.8); $dotBrush.Dispose() }
  }
  if ($p) { $p.Dispose() }
  $g.Dispose()
  return $bmp
}
$trayFrames = @{ok='tick'; warn='warn'; none='none'}
foreach ($i in 0..7) { $trayFrames["spin$i"] = 'spin' }
foreach ($name in @($trayFrames.Keys)) { $trayFrames["ready-$name"] = $trayFrames[$name] }

function New-TrayBitmap([int]$size, $name, $light) {
  $angle = 0
  if ($name -match 'spin(\d)$') { $angle = 45 * [int]$Matches[1] }
  if ($light) { $ink = C 27 27 27; $blue = C 0 95 184; $amber = C 179 89 0 }
  else { $ink = C 255 255 255; $blue = C 96 205 255; $amber = C 255 179 71 }
  New-Box $size $trayFrames[$name] $angle $ink $blue $amber ($name -like 'ready-*')
}

if ($PSBoundParameters.ContainsKey('ExportIcons')) {
  Add-Type -AssemblyName System.Drawing
  $folder = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ExportIcons))
  foreach ($theme in 'light','dark') {
    $light = $theme -eq 'light'
    $bg = if ($light) { C 249 249 249 } else { C 43 43 43 }
    foreach ($size in 16,20,24,32) {
      foreach ($name in $trayFrames.Keys) {
        $bmp = New-TrayBitmap $size $name $light
        try {
          $preview = New-Object Drawing.Bitmap($size, $size)
          try {
            $g = [Drawing.Graphics]::FromImage($preview)
            try { $g.Clear($bg); $g.DrawImageUnscaled($bmp, 0, 0) } finally { $g.Dispose() }
            $preview.Save("$($folder.FullName)\$theme-$size-$name.png", [Drawing.Imaging.ImageFormat]::Png)
          } finally { $preview.Dispose() }
        } finally { $bmp.Dispose() }
      }
    }
  }
  exit 0
}

function Test-UpdateReady {
  return ($update.offer -and $update.phase -notin 'prepare','start')
}
function Get-TrayFrame($s, $frame) {
  $prefix = if (Test-UpdateReady) { 'ready-' } else { '' }
  if ($s.SkipAttention -or $s.State -in 'failed','old','full','unfinished','check') { return "${prefix}warn" }
  if ($s.State -eq 'running') { return "${prefix}spin$frame" }
  if ($s.State -eq 'ok') { return "${prefix}ok" }
  return "${prefix}none"
}
function Format-TrayTip([string]$title) {
  $suffix = ''
  if (Test-UpdateReady) {
    $suffix = $Dot + $(if ($dutch) { 'Update klaar' } else { 'Update ready' })
  }
  return $title.Substring(0, [Math]::Min($title.Length, 63 - $suffix.Length)) + $suffix
}

$exporting = $PSBoundParameters.ContainsKey('ExportPanel')
if ($exporting) {
  if ($PSBoundParameters.Count -ne 1 -or !$ExportPanel) { throw 'Use -ExportPanel FOLDER on its own' }
  $Demo = $true
  $config = @{}
} else {
if (!$AppRoot) {
  $installed = & "$PSScriptRoot\installed-version.ps1"
  if ($installed) { & "$installed\tray.ps1" @PSBoundParameters -AppRoot $PSScriptRoot; exit $LASTEXITCODE }
  $AppRoot = $PSScriptRoot
}
. "$PSScriptRoot\backup-common.ps1"
. "$PSScriptRoot\update.ps1"
if ($SelfTest) { $LogDir = Join-Path $PSScriptRoot 'samples' }
if (!$LogDir) { $LogDir = "$base\$logsName" }
$base = Split-Path -Parent ([IO.Path]::GetFullPath($LogDir))
if ($SelfTest) { $base = $LogDir }
$NowTask = $StopTasks[1]
$statusPath = Join-Path $LogDir $statusName
$checkPath = Join-Path $LogDir $checkName
$usagePath = Join-Path $base $usageName
$NoteFile = Join-Path $AppRoot 'notified.txt'
$ErrFile = Join-Path $AppRoot 'tray-error.log'
}
$themePath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$demoFiles = 'Pictures/2024/summer/IMG_2041.jpg','Documents/school/notes.docx'
$tailLimit = 256KB

# Every word on screen
function Get-Words {
$W = @{
  Running     = 'Backing up'
  Done        = 'Backup done'
  Attention   = 'Backup needs attention'
  Unknown     = 'Backup'
  StepGames   = 'Copying game saves'
  StepWait    = 'Connecting to your backup box'
  StepWindows = 'Step 1 of 2: Windows files'
  StepWsl     = 'Step 2 of 2: WSL home'
  Scanning    = 'Looking for new and changed files'
  Last        = 'Last backup: {0}'
  LastNone    = 'No finished backup found yet'
  AllFine     = 'Everything went fine'
  Failed      = 'The last backup did not work'
  Old         = 'No backup for {0} days'
  Progress    = '{0} of {1} GiB ({2}%)'
  Left        = 'about {0} left'
  ShowFiles   = 'Click to see what is being backed up'
  HideFiles   = 'Hide the list'
  NoFiles     = 'Nothing is being sent right now.'
  Counts      = 'Last backup sent {0} new and {1} changed files.'
  Now         = 'Back up now'
  Starting    = 'Starting the backup'
  StartingSub = 'This can take a minute'
  FailTitle   = 'The backup did not work'
  OldTitle    = 'No backup for {0} days'
  OldText     = 'Leave the computer on for a while with internet, and it makes one by itself. Or click Back up now.'
  Quit        = 'Close this icon'
  Today       = 'today at {0}'
  Yesterday   = 'yesterday at {0}'
  Tomorrow    = 'tomorrow at {0}'
  AllBackedUp = 'All backed up'
  Took        = 'took {0} min'
  Next        = 'Next attempt around {0}'
  SendingNow  = 'Recent files'
  NewFiles    = 'new files'
  ChangedFiles = 'changed files'
  FailSub     = 'It tries again at the next backup time'
  OldSub      = 'Leave the computer on with internet for a while'
}
$W.At = ' at '; $W.LessMin = 'less than a minute'; $W.H = 'h'; $W.Stop = 'Stop backup'; $W.Stopping = 'Stopping the backup'
$W.FullTitle = 'Backup storage almost full'; $W.FullSub = 'Time to make room or a bigger box'; $W.FullText = 'The backup box is {0}% full. Nothing is lost yet.'
$W.RequestFailed = 'The backup request could not be completed. Please check the computer backup settings.'
$W.StopUnconfirmed = 'Could not confirm that all parts stopped. Please check the backup.'
$W.Cleanup = 'Cleaning up older backups'
$W.Finish = 'Finishing up'
$W.Unavailable = 'Backup status unavailable'
$W.Unfinished = 'The last backup did not finish'; $W.CheckAttention = 'The backup check needs attention'; $W.UsageDate = 'Measured {0}'
$W.StopSub = 'The next backup carries on where this one stopped'; $W.StepAll = 'Backup files'; $W.Soon = 'within the hour'
$W.Cloud = 'Copying online files'; $W.Device = 'Copying local folders'; $W.Snapshot = 'Taking a snapshot'
$W.Versions = 'Earlier copies are in versions.'; $W.FullHelp = 'Check the verification log.'
$W.UpdateNow = 'Update now (version {0})'; $W.Updating = 'Updating to version {0}'; $W.UpdateTitle = 'A new version is ready'
$W.UpdateText = 'Right-click the backup icon and choose "Update now". It takes a minute or two and your backups stay safe.'
$W.UpdateWait = 'You can keep using the computer. The backup icon disappears for a moment and comes back by itself.'
$W.UpdateBusy = 'A backup is running. You get a message when it is done, and then you can update.'
$W.UpdateAgain = 'You can update now'; $W.UpdateDone = 'The backup app is updated'; $W.UpdateDoneText = 'You now have version {0}. Your backups go on as usual.'
$W.UpdateFailed = 'The update did not work'
$W.UpdateFolder = 'Windows does not let you change the folder of the backup app, so ask the person who installed it to do the update; your backups go on as usual.'
$W.UpdateDownload = 'The new version could not be downloaded, so you keep the version you had and your backups go on as usual.'
$W.UpdateCheck = 'The downloaded version did not pass the safety check, so it was not installed and your backups go on as usual.'
$W.UpdateBroken = 'The new version could not be installed or did not work, so you keep the version you had and your backups go on as usual.'
if (!$config.wsl) { $W.StepWindows = 'Windows files' }
if ($dutch) {
  $W = @{
    Running = 'Back-up wordt gemaakt'; Done = 'Back-up klaar'; Attention = 'Back-up heeft aandacht nodig'; Unknown = 'Back-up'
    StepGames = 'Spelgegevens kopiëren'; StepWait = 'Verbinding maken'; StepWindows = 'Windows-bestanden'; StepWsl = 'WSL-bestanden'; StepAll = 'Back-upbestanden'
    Scanning = 'Bestanden vergelijken'; Last = 'Laatste back-up: {0}'; LastNone = 'Nog geen back-up gevonden'
    AllFine = 'Alles is goed gegaan'; Failed = 'De laatste back-up is niet gelukt'; Old = 'Al {0} dagen geen back-up'
    Progress = '{0} van {1} GiB ({2}%)'; Left = 'nog ongeveer {0}'; ShowFiles = ''; HideFiles = ''
    NoFiles = 'Er wordt nu niets verstuurd.'; Counts = ''; Now = 'Nu back-up maken'
    Starting = 'Back-up wordt gestart'; StartingSub = 'Dit kan een minuutje duren'
    FailTitle = 'De back-up is niet gelukt'
    OldTitle = 'Al {0} dagen geen back-up'; OldText = 'Laat de computer een tijdje aanstaan met internet, dan maakt hij er vanzelf een. Of klik op Nu back-up maken.'
    Quit = 'Dit icoontje sluiten'; Today = 'vandaag om {0}'; Yesterday = 'gisteren om {0}'; Tomorrow = 'morgen om {0}'
    AllBackedUp = 'Back-up klaar'; Took = 'duurde {0} min'; Next = 'Volgende poging rond {0}'
    SendingNow = 'Recente bestanden'; NewFiles = 'nieuwe bestanden'; ChangedFiles = 'gewijzigde bestanden'
    FailSub = 'Hij probeert het vanzelf opnieuw'; OldSub = 'Laat de computer een tijdje aanstaan met internet'
    At = ' om '; LessMin = 'minder dan een minuut'; H = 'uur'; Stop = 'Back-up stoppen'; Stopping = 'Back-up wordt gestopt'
    StopSub = 'De volgende back-up gaat verder waar deze stopte'; Soon = 'binnen een uur'
    RequestFailed = 'Het is niet gelukt. Vraag iemand om naar de back-upinstellingen te kijken.'
    StopUnconfirmed = 'Het stoppen is nog niet bevestigd. Vraag even hulp.'
    Cleanup = 'Oude versies opruimen'; Finish = 'Back-up afronden'
    Cloud = 'Online bestanden kopiëren'; Device = 'Lokale mappen kopiëren'; Snapshot = 'Extra kopie van de computer maken'
    Versions = 'Tot de back-up klaar is, vind je vorige kopieën in versions.'
    Unavailable = 'Back-upstatus nu niet beschikbaar'
    Unfinished = 'De laatste back-up is niet afgemaakt'; CheckAttention = 'De back-upcontrole heeft aandacht nodig'; UsageDate = 'Gemeten {0}'
    FullHelp = 'Vraag even hulp.'; FullTitle = 'Back-up-opslag bijna vol'; FullSub = 'Ongeveer {0}% vol'
    FullText = 'De opslag is ongeveer {0}% vol. Vraag even hulp.'
    UpdateNow = 'Nu bijwerken (versie {0})'; Updating = 'Bezig met bijwerken naar versie {0}'; UpdateTitle = 'Er is een nieuwe versie'
    UpdateText = 'Klik met de rechtermuisknop op het back-upicoontje en kies "Nu bijwerken". Het duurt een paar minuten en je back-ups blijven veilig.'
    UpdateWait = 'Je kunt de computer gewoon blijven gebruiken. Het back-upicoontje verdwijnt even en komt vanzelf terug.'
    UpdateBusy = 'Er wordt nu een back-up gemaakt. Je krijgt een bericht als die klaar is, en dan kun je bijwerken.'
    UpdateAgain = 'Je kunt nu bijwerken'; UpdateDone = 'Het back-upprogramma is bijgewerkt'; UpdateDoneText = 'Je hebt nu versie {0}. Je back-ups gaan gewoon door.'
    UpdateFailed = 'Het bijwerken is niet gelukt'
    UpdateFolder = 'Je mag van Windows de map van het back-upprogramma niet veranderen, dus vraag degene die het heeft geïnstalleerd om het bij te werken; je back-ups gaan gewoon door.'
    UpdateDownload = 'De nieuwe versie kon niet worden gedownload, dus je houdt de versie die je had en je back-ups gaan gewoon door.'
    UpdateCheck = 'De gedownloade versie kwam niet door de veiligheidscontrole, dus die is niet geïnstalleerd en je back-ups gaan gewoon door.'
    UpdateBroken = 'De nieuwe versie kon niet worden geïnstalleerd of werkte niet, dus je houdt de versie die je had en je back-ups gaan gewoon door.'
  }
}
$W.Skipped = if ($dutch) { 'Bestanden overgeslagen: {0}' } else { 'Files skipped: {0}' }
$W.BusyWeek = if ($dutch) { 'Al 7 dagen in gebruik. Sluit het programma en probeer opnieuw.' } else { 'In use for 7 days. Close the program and try again.' }
$W.Retry = if ($dutch) { 'Opnieuw proberen' } else { 'Try again' }
$W.WaitStop = if ($dutch) { 'De huidige stap wordt eerst afgemaakt' } else { 'Waiting for the current step to finish' }
$W.Stopped = if ($dutch) { 'Back-up gestopt' } else { 'Backup stopped' }
$W.UpdateShort = if ($dutch) { 'Bijwerken' } else { 'Update' }
$W.UpdatingShort = if ($dutch) { 'Bezig met bijwerken' } else { 'Updating' }
return $W
}
$W = Get-Words
$Dot = ' ' + [char]0x00B7 + ' '
$ArrowRight = [char]0x25B8
$ArrowDown  = [char]0x25BE

function Write-Err([string]$m) {
  if ($exporting -or $SelfTest -or ($Check -and $Demo)) { throw $m }
  try { Add-Content -Encoding UTF8 -LiteralPath $ErrFile -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $m) } catch { Write-Warning "Tray log: $_" }
}

if ($FindUpdate -or $PrepareUpdate) {
  try {
    if ($FindUpdate) { Find-Update } else { Save-Update $PrepareUpdate; 'ready' }
    exit 0
  } catch { $updateStep; "$_"; exit 1 }
}

function Format-When($t) {
  $now = Get-Date
  $hm = $t.ToString('HH:mm')
  if ($t.Date -eq $now.Date) { return ($W.Today -f $hm) }
  if ($t.Date -eq $now.Date.AddDays(-1)) { return ($W.Yesterday -f $hm) }
  return $t.ToString('d MMM') + $W.At + $hm
}

function Format-Eta([string]$eta) {
  if (-not $eta) { return '' }
  $p = @($eta.Split(':') | ForEach-Object { [int]$_ })
  $sec = 0; foreach ($x in $p) { $sec = $sec * 60 + $x }
  if ($sec -lt 60) { return $W.LessMin }
  $min = [math]::Ceiling($sec / 60)
  if ($min -lt 60) { return "$min min" }
  $h = [math]::Floor($min / 60); $m = $min % 60
  if ($m -eq 0) { return "$h $($W.H)" }
  return "$h $($W.H) $m min"
}

function Set-Progress($doneBytes,$totalBytes,$seconds,$names) {
  $tail.files = @($names | Where-Object { $_ } | Select-Object -First 4)
  $tail.done = $tail.total = $null
  $tail.percent = -1
  $tail.eta = ''
  if ($totalBytes -gt 0) {
    $tail.done = ([double]$doneBytes / 1GB).ToString('0.0')
    $tail.total = ([double]$totalBytes / 1GB).ToString('0.0')
    $tail.percent = [math]::Min(100.0,[math]::Floor(100.0 * $doneBytes / $totalBytes))
    # Both JSON formats use seconds, including whole days. Restic's first estimates can be centuries.
    if ($null -ne $seconds -and [string]$seconds -ne '-' -and [double]$seconds -gt 0 -and [double]$seconds -lt 30 * 86400) { $tail.eta = [string][long][math]::Ceiling([double]$seconds) }
  }
}

function Read-Progress($record,$s) {
  # Only backup runs' logs (yyyy-MM-dd_HHmm[ss].log); drive.log and check-*.log sit beside them.
  $path = Join-Path $LogDir "$($record.run_id).log"
  if ($record.log -ne [IO.Path]::GetFullPath($path) -or !(Test-Path -LiteralPath $path)) { return }
  $key = "$path/$($record.started)/$($record.phase)/$($record.offset)"
  if ($script:tail.key -ne $key) {
    $script:tail = @{key=$key; position=[long]$record.offset; files=@(); percent=-1; fragment=[byte[]]@(); skip=$false}
  }
  $stream = [IO.File]::Open($path,'Open','Read','ReadWrite, Delete')
  try {
    if ($stream.Length -lt $tail.position) { throw 'Progress log was truncated' }
    if ($stream.Length - $tail.position -gt $tailLimit) {
      $tail.position = $stream.Length - $tailLimit
      $tail.skip = $true
      $tail.fragment = [byte[]]@()
    }
    if ($stream.Length -eq $tail.position) {
      $s.Files=$tail.files; $s.Percent=$tail.percent; $s.DoneGB=$tail.done; $s.TotalGB=$tail.total; $s.Eta=$tail.eta
      return
    }
    $stream.Position = $tail.position
    $buffer = [byte[]]::new($tailLimit + $tail.fragment.Length)
    $tail.fragment.CopyTo($buffer,0)
    $length = $tail.fragment.Length + $stream.Read($buffer,$tail.fragment.Length,$tailLimit)
    $tail.position = $stream.Position
  } finally { $stream.Dispose() }
  $start = 0
  while ($start -lt $length) {
    $end = [array]::IndexOf($buffer,[byte]10,$start,$length-$start)
    if ($end -lt 0) { break }
    $line = $utf8.GetString($buffer,$start,$end-$start).TrimStart([char]0xFEFF)
    $start = $end + 1
    if ($tail.skip) { $tail.skip = $false; continue }
    if (!$line.StartsWith('{')) { continue }
    try {
      $eventData = $line | ConvertFrom-Json
      if ($eventData.message_type -eq 'status') {
        Set-Progress ([long]$eventData.bytes_done) $eventData.total_bytes $eventData.seconds_remaining $eventData.current_files
      } elseif ($eventData.stats) {
        $stats = $eventData.stats
        $tail.stats = $stats
        $names = @($stats.transferring | ForEach-Object { $_.name })
        Set-Progress $stats.bytes $stats.totalBytes $stats.eta $names
      } elseif ($eventData.level -eq 'error') {
        # Retries are already logged. Only the tool exit code decides the run result.
        $tail.lastError = $eventData.msg
      } elseif ($eventData.object -and $eventData.msg -match 'Copied \(') {
        $tail.files = @((@($eventData.object) + $tail.files) | Select-Object -First 4)
      }
    } catch { Write-Err "Progress: $_" }
  }
  if ($length-$start -gt $tailLimit) { $tail.skip=$true; $start=$length }
  $tail.fragment = [byte[]]::new($length-$start)
  [array]::Copy($buffer,$start,$tail.fragment,0,$length-$start)
  $s.Files=$tail.files; $s.Percent=$tail.percent; $s.DoneGB=$tail.done; $s.TotalGB=$tail.total; $s.Eta=$tail.eta
}

function Get-BackupTask([string]$name) {
  if ($Demo) { return @{State=3} }
  # The ScheduledTasks cmdlets can query the console buffer in EndProcessing
  # even with progress hidden. The logon task has no console reader.
  $scheduler = New-Object -ComObject Schedule.Service
  $scheduler.Connect()
  $task = $scheduler.GetFolder('\').GetTask($name)
  if (!$task) { throw "Backup task unavailable: $name" }
  return $task
}
function Get-RunningBackupTasks {
  foreach ($name in $StopTasks) {
    $task = Get-BackupTask $name
    $state = $task.State
    if ($null -eq $state) { throw "Cannot read backup task state: $name" }
    if ($state -eq 4) { $task } # TASK_STATE_RUNNING
  }
}
function Get-BackupTaskRunning {
  if ($SelfTest) { return $script:testBusy }
  return (@(Get-RunningBackupTasks).Count -gt 0)
}
function Test-RunOwner($record) {
  try {
    # The unelevated tray cannot read StartTime on the elevated task.
    # Win32_Process exposes creation time to microsecond precision.
    if ("$($record.owner)" -notmatch '^[1-9]\d*$') { return $false }
    $owner = Get-CimInstance Win32_Process -Filter "ProcessId=$($record.owner)" -Property Name,CreationDate -ErrorAction Stop
    if ($owner.Name -ne 'powershell.exe' -or !$owner.CreationDate) { return $false }
    $ticks = [long]$record.owner_start
    return $owner.CreationDate.ToUniversalTime().Ticks -eq ($ticks - $ticks % 10)
  } catch {
    Write-Err "Backup owner: $_"
    return $false
  }
}
function Get-Status {
  $now = Get-Date
  $s = @{State='unknown'; Percent=-1; Files=@(); Step=''; Busy=$false}
  try {
    $text = Read-Text $statusPath
    # A record seen before can be missing for a moment while the backup replaces it.
    for ($try = 0; !$text -and $script:status.Id -and $try -lt 25; $try++) {
      Start-Sleep -Milliseconds 10
      $text = Read-Text $statusPath
    }
    $record = $text | ConvertFrom-Json
    $s.Busy = Get-BackupTaskRunning
    if ($isCloud) {
      # Confirmed differences take priority over an incomplete check.
      $verification = Read-Text $checkPath | ConvertFrom-Json
      if ($verification.attention -or $verification.result -eq 'DIFFERENCES') {
        $s.CheckId = $verification.when
      }
    }
    if ($s.Busy -and $record.state -ne 'running') {
      $s.State = 'starting'
      return $s
    }
    if (!$record) {
      if ($isCloud) {
        $saved = Read-Text "$base\$checkpointName"
        if ($saved) { $s.Anchor = [datetime]::Parse($saved) }
      }
      $s.First = $script:firstSeen
      if ($s.CheckId) { $s.State='check' }
      elseif ($s.First) {
        if ((Get-Days $s) -ge $WarnDays) { $s.State='old' }
      }
      return $s
    }
    if ($record.run_id -notmatch '^\d{4}-\d\d-\d\d_\d{6}$' -or $record.state -notin 'running','ok','stopped','failed') { throw 'Invalid run record' }
    $s.Id = $record.run_id
    $s.First = if ($record.first) { [datetime]$record.first } else { [datetime]$record.started }
    if ($record.last_ok -and [datetime]$record.last_ok -le $now) {
      $s.LastOk = [datetime]$record.last_ok
    }
    if ($record.checkpoint) { $s.Anchor = [datetime]$record.checkpoint }
    if ($record.state -eq 'running') {
      if (!$s.Busy) { $s.State='unfinished'; return $s }
      if (!(Test-RunOwner $record)) {
        $s.State='starting'
        $s.Unfinished=$true
        $s.Id=$null
        return $s
      }
      if ($record.phase -eq 'finishing') { $s.State='cleanup'; return $s }
      $s.Stopping = $record.phase -ne 'publish' -and (Read-Text "$base\$stopName") -ceq $record.started
      $s.Publishing = $record.phase -eq 'publish'
      $s.State='running'
      $s.Step = switch -Regex ($record.phase) {
        '^cloud' { $W.Cloud }
        '^verify$' { if ($dutch) { 'Online bestanden controleren' } else { 'Checking online files' } }
        '^device' { $W.Device }
        '^snapshot$' { $W.Snapshot }
        '^games$' { $W.StepGames }
        '^wait$' { $W.StepWait }
        '^windows$' { $W.StepWindows }
        '^wsl$' { $W.StepWsl }
        '^starting$' { $W.Starting }
        default { $W.Finish }
      }
      $s.VersionHint = $isCloud -and $record.phase -ne 'starting'
      $s.Copy = $record.phase -match '^(cloud|device|verify)'
      $s.InRestic = $record.phase -in 'windows','wsl','snapshot'
      if ($s.Copy -or $s.InRestic) {
        try { Read-Progress $record $s } catch { Write-Err "Reading progress: $_" }
      }
      return $s
    }
    if (!$record.finished) { throw 'Missing finish time' }
    $s.LastEnd = [datetime]$record.finished
    if ($record.state -eq 'stopped') { $s.State='stopped' }
    elseif ($record.state -eq 'failed') { $s.State='failed'; $s.Reason=Format-Failure $record }
    elseif (!$s.LastOk) { throw 'Invalid success time' }
    elseif (($now - $s.LastOk).TotalDays -ge $WarnDays) { $s.State='old' }
    else {
      $s.State='ok'
      $s.Skipped = $record.skipped.Count
      foreach ($file in $record.skipped) {
        if (Test-LongSkip @($file) $now) { $s.SkipAttention = $true }
      }
      $elapsed = ([datetimeoffset]$record.finished - [datetimeoffset]$record.started).TotalMinutes
      if ($elapsed -ge 0) { $s.Minutes = [math]::Ceiling($elapsed) }
      $s.New=$record.result.new; $s.Changed=$record.result.changed
    }
    if ($s.CheckId -and $s.State -eq 'ok') { $s.State='check' }
    if ($record.state -eq 'ok' -and $s.State -in 'ok','check') {
      try {
        $usage = Read-Text $usagePath
        if ($usage -match '^(\d+) (.+)$') {
          $measured = [datetime]$Matches[2]
          if ($measured -le $now -and $measured -ge $now.AddDays(-$usageDays) -and $measured -ge [datetime]$record.started) {
            $s.UsedBytes = [long]$Matches[1]
            $s.UsageDate = $measured
            if ($quota) {
              $s.FullPct = [math]::Floor(100.0 * $s.UsedBytes / $quota)
              if ($s.State -eq 'ok' -and $s.FullPct -ge $warnPercent) { $s.State='full' }
            }
          }
        }
      } catch { Write-Err "Reading storage usage: $_" }
    }
  } catch {
    Write-Err "Status: $_"
    $s.State='unavailable'; $s.Busy=$true
  }
  return $s
}

function Get-Days($s) {
  $t = $s.LastOk; if (-not $t) { $t = $s.First }; if (-not $t) { return 0 }
  return [int][math]::Floor(((Get-Date) - $t).TotalDays)
}

function Next-Backup($s) {
  $now = Get-Date
  if ($intervalHours) {
    $next = $now.Date.AddHours($now.Hour + 1)
    try {
      if ($Demo) { return $next }
      $planned = if (!$SelfTest) { (Get-BackupTask $StopTasks[0]).NextRunTime }
      if ($planned -gt $now) { $next = $planned }
    } catch { Write-Err "Schedule: $_" }
    if ($s.State -ne 'unfinished' -and $s.Anchor -and $s.Anchor -le $now) {
      while ($next -lt $s.Anchor.AddHours($intervalHours)) { $next = $next.AddHours(1) }
    }
    return $next
  }
  if ($s.State -eq 'unfinished' -or !$s.Anchor -or $s.Anchor.Date -ne $now.Date) {
    foreach ($hour in $dailyHours) { if ($now.Date.AddHours($hour) -gt $now) { return $now.Date.AddHours($hour) } }
  }
  return $now.Date.AddDays(1).AddHours($dailyHours[0])
}
function Notify($s) {
  if (!$config.notifications.reminders -or $Demo -or $s.State -in 'running','starting','cleanup','unavailable','unknown') { return }
  if ((Get-Days $s) -ge $WarnDays) {
    $title = if ($s.LastOk) { $W.OldTitle -f (Get-Days $s) } else { $W.LastNone }
    Send-Reminder "old $((Get-Date).ToString('yyyy-MM-dd'))" $title $W.OldText
  }
}
function Format-StorageBytes([long]$bytes) {
  foreach ($unit in 'TB','GB','MB','KB') {
    $scale = @{TB=1e12; GB=1e9; MB=1e6; KB=1e3}[$unit]
    if ($bytes -ge $scale) { return '{0:0.##} {1}' -f ($bytes / $scale),$unit }
  }
  return "$bytes B"
}
function Format-Usage($s) {
  $amount = if ($null -eq $s.UsedBytes) {
    if ($dutch) { 'onbekend' } else { 'unknown' }
  } else { Format-StorageBytes $s.UsedBytes }
  if (!$quota) {
    if ($dutch) { return "Gebruikt: $amount (gegevens van deze back-up)" }
    return "Used: $amount (this backup's data)"
  }
  $limit = Format-StorageBytes $quota
  if ($dutch) { return "Gebruikt $amount van $limit" }
  return "Used $amount of $limit"
}
function Format-Failure($record) {
  if ($record.phase -eq 'verify') {
    if ($record.result.reason -eq 'differences') {
      if ($dutch) { return 'Verschillen gevonden in de online back-up' }
      return 'Online backup differences found'
    }
    if ($dutch) { return 'Controle van online bestanden mislukt' }
    return 'Online file verification failed'
  }
  $r = @{}
  foreach ($field in 'windows','wsl','restic','reason','missing','cloud','device') {
    $flag = $field + 'Skipped'
    if (!$record.result.$flag) { $r[$field] = $record.result.$field }
  }
  foreach ($set in "Windows","WSL","restic") {
    if ($r.$set -eq 3) {
      $label = if ($set -eq "restic") { "Restic" } else { $set }
      if ($dutch) { return "$label kon sommige bestanden niet lezen (restic 3)" }
      return "$label could not read some files (restic 3)"
    }
  }
  if ($dutch) {
    switch ($r.reason) {
      'passwordFile' { return 'Controleer noPassword. Er staat ook een password.txt.' }
      'space' { return 'Er is te weinig opslagruimte' }
      'access' { return 'Toegang geweigerd' }
      'locked' { return 'De back-upopslag is vergrendeld' }
      'connection' { return 'Verbinding maken is mislukt' }
      'tool' { return 'Een back-upprogramma kon niet starten' }
    }
    if ($r.missing) { return "Ontbrekende paden ($($r.missing))" }
    foreach ($set in 'Windows','WSL') {
      if ($r.$set) { return "$set back-up mislukt (restic $($r.$set))" }
    }
    if ($r.cloud) { return "Online bestanden kopiëren mislukt (rclone $($r.cloud))" }
    if ($r.device) { return "Lokale mappen kopiëren mislukt (rclone $($r.device))" }
    if ($r.restic) { return "Extra kopie mislukt (restic $($r.restic))" }
    switch -Regex ($record.phase) {
      '^cloud' { return 'Online bestanden kopiëren mislukt' }
      '^device' { return 'Lokale mappen kopiëren mislukt' }
      '^snapshot' { return 'Extra kopie mislukt' }
      '^publish' { return 'Resultaat opslaan mislukt' }
      '^finishing' { return 'Opruimen of afronden mislukt' }
      default { return 'Voorbereiden mislukt. Controleer het logboek.' }
    }
  }
  switch ($r.reason) {
    'passwordFile' { return 'Check noPassword. A password.txt file is also present.' }
    'space' { return 'There is not enough storage space' }
    'access' { return 'Access was denied' }
    'locked' { return 'The backup repository is locked' }
    'connection' { return 'Could not connect to backup storage' }
    'summary' { return 'A backup summary was missing' }
    'paths' { return 'No folders on the backup list were found' }
    'tool' { return 'A backup program could not start' }
  }
  if ($r.cloud) { return "Online copy failed (rclone $($r.cloud))" }
  if ($r.device) { return "Local copy failed (rclone $($r.device))" }
  if ($r.restic) { return "Snapshot failed (restic $($r.restic))" }
  if ($r.missing) { return "Missing backup paths ($($r.missing))" }
  foreach ($set in 'Windows','WSL') {
    if ($r.$set) { return "$set backup failed (restic $($r.$set))" }
  }
  switch ($record.phase) {
    'windows' { 'Could not back up Windows files' }
    'wsl' { 'Could not complete the WSL backup or verify both summaries' }
    'wait' { 'Could not connect to backup storage' }
    'finishing' { 'Cleanup or final reporting failed' }
    default { 'Backup preparation failed. Check the run log.' }
  }
}
if ($SelfTest) {
  $script:failures = 0
  function Test-Case($name,[scriptblock]$test) {
    try {
      $results = @(& $test)
      if ($results.Count -ne 1 -or $results[0] -isnot [bool] -or !$results[0]) { throw 'Unexpected result' }
      Write-Output "PASS $name"
    } catch { $script:failures++; Write-Output "FAIL ${name}: $_" }
  }
  . "$PSScriptRoot\backup-steps.ps1"
  Test-Case 'update mark follows the offer on every tray frame' {
    $cases = @{ok='ok'; failed='warn'; old='warn'; full='warn'; unfinished='warn'; check='warn'; unknown='none'}
    foreach ($phase in 'absent','find','prepare','start','') {
      $update = @{phase=$phase; offer='1.2.0'}
      if ($phase -eq 'absent') { $update.offer = $null }
      $prefix = if ($phase -in 'find','') { 'ready-' } else { '' }
      foreach ($state in $cases.Keys) {
        $key = Get-TrayFrame @{State=$state} 0
        if ($key -ne ($prefix + $cases[$state]) -or !$trayFrames.ContainsKey($key)) { throw "$phase $state gave $key" }
      }
      if ((Get-TrayFrame @{State='ok';SkipAttention=$true} 0) -ne "${prefix}warn") { return $false }
      foreach ($frame in 0..7) {
        $key = Get-TrayFrame @{State='running'} $frame
        if ($key -ne "${prefix}spin$frame" -or !$trayFrames.ContainsKey($key)) { throw "$phase frame $frame gave $key" }
      }
    }
    $true
  }
  Test-Case 'update text fits the 63-character tray tip in both languages' {
    foreach ($dutch in $false,$true) {
      $update = @{offer='1.2.0'; phase=''}
      $suffix = if ($dutch) { 'Update klaar' } else { 'Update ready' }
      $tip = Format-TrayTip ('x' * 80)
      if ($tip.Length -ne 63 -or !$tip.EndsWith($Dot + $suffix)) { return $false }
      $update.phase = 'prepare'
      if ((Format-TrayTip 'short') -ne 'short') { return $false }
      $update.phase = ''; $update.offer = $null
      if ((Format-TrayTip ('x' * 80)) -ne ('x' * 63)) { return $false }
    }
    $true
  }
  Test-Case 'plain tray frames match the original box pixel for pixel' {
    Add-Type -AssemblyName System.Drawing
    foreach ($light in $false,$true) {
      if ($light) { $ink = C 27 27 27; $blue = C 0 95 184; $amber = C 179 89 0 }
      else { $ink = C 255 255 255; $blue = C 96 205 255; $amber = C 255 179 71 }
      foreach ($size in 16,20,24,32) {
        foreach ($name in 'ok','warn','none','spin0','spin1','spin2','spin3','spin4','spin5','spin6','spin7') {
          $glyph = switch ($name) { ok {'tick'} warn {'warn'} none {'none'} default {'spin'} }
          $angle = if ($glyph -eq 'spin') { [int]$name.Substring(4) * 45 } else { 0 }
          $expected = New-Box $size $glyph $angle $ink $blue $amber
          $actual = New-TrayBitmap $size $name $light
          $marked = New-TrayBitmap $size "ready-$name" $light
          try {
            $different = $false
            for ($x = 0; $x -lt $size; $x++) {
              for ($y = 0; $y -lt $size; $y++) {
                $pixel = $actual.GetPixel($x,$y).ToArgb()
                if ($pixel -ne $expected.GetPixel($x,$y).ToArgb()) { throw "$name $size changed at $x,$y" }
                if ($pixel -ne $marked.GetPixel($x,$y).ToArgb()) {
                  $different = $true
                  $dx = $x - 18 * $size / 24
                  $dy = if ($size -eq 16) { $y - 3 } else { $y - 5.25 * $size / 24 }
                  $limit = if ($size -eq 16) { 4 } else { 6.25 * $size / 24 }
                  # Include pixels whose area intersects the circular edge.
                  $dx = [Math]::Max(0.0, [Math]::Abs($dx) - 0.5)
                  $dy = [Math]::Max(0.0, [Math]::Abs($dy) - 0.5)
                  if ($dx*$dx + $dy*$dy -gt $limit*$limit) { throw "$name $size outside mark at $x,$y" }
                }
              }
            }
            if (!$different) { throw "$name $size has no mark" }
          } finally { $expected.Dispose(); $actual.Dispose(); $marked.Dispose() }
        }
      }
    }
    $true
  }
  Test-Case 'incomplete snapshots identify unreadable files in both languages' {
    foreach ($set in 'restic','windows','wsl') {
      $record = @{phase='snapshot';result=@{$set=3}}
      $dutch = $true
      if ((Format-Failure $record) -notlike '*niet lezen*') { return $false }
      $dutch = $false
      if ((Format-Failure $record) -notlike '*could not read*') { return $false }
    }
    $true
  }
  Test-Case 'redirected folders cannot share their original destination with another source' {
    function Get-ProfileFolders($name) {
      if ($name -eq 'Documents') { @{name='Documents';path='redirected'}; @{name='Documents-original';path='original'} }
      else { @{name=$name;path='another'} }
    }
    $folders = @('Documents')
    if (((Get-CopyJobs).src -join ',') -ne 'source:,redirected,original') { return $false }
    $folders += 'Documents-original'
    try { $null = Get-CopyJobs; return $false } catch { $_ -like '*Duplicate copy destination*' }
  }
  Test-Case 'migration skips existing files and reports conflicts' {
    function rclone.exe { $commands.Add(($args -join ' ')); $script:LASTEXITCODE = [int]($args[0] -eq 'check') }
    $commands = [Collections.Generic.List[string]]::new()
    try { & "$PSScriptRoot\migrate.ps1" 'archive:' 'online:'; return $false } catch { if ($_ -notlike '*Review differences*') { throw } }
    $limits = '--transfers 2 --checkers 4 --timeout 5m --retries 3 --low-level-retries 10'
    $commands[0] -eq "copy archive: online: --ignore-existing $limits" -and $commands[1] -eq "check archive: online: --one-way --download $limits"
  }
  Test-Case 'lock access failures are recorded and rethrown' {
    function Open-Lock { throw 'access denied' }
    function Add-VerifiedLine($path,$line) { $state.line = $line }
    $state = @{}
    try { $null = Open-BackupLock 'test'; return $false } catch {
      $_ -like '*access denied*' -and $state.line -like '*access denied*'
    }
  }
  function Invoke-TestCheck($scenario,$state) {
    $job = @{name='online';src='online:';dst='target:';filter=@('--exclude','skip')}
    $config = @{copy=@{check='full'}}
    if ($scenario -like 'sample*') { $config.copy.check = 'sample' }
    $now = Get-Date; $run = @{result=@{}}
    $storage = @{inventory='[{"Path":"edited","Size":4,"Hashes":{"md5":"old"}},
                            {"Path":"stable","Size":4,"ModTime":"yesterday"}]'}
    $listing = '[{"Path":"edited","Size":4,"Hashes":{"md5":"new"}},
                 {"Path":"stable","Size":4,"ModTime":"yesterday"},
                 {"Path":"folder/new [1]{a}*?\\ file","Size":1}]'
    $state.calls = 0
    function Set-Phase {}
    function Log($message) { $state.log += @($message) }
    function Read-Text($path) { $storage[$path] }
    function Save-Text($path,$value) {
      $storage[$path] = $value
      if ($path -like '*check.json') { $state.check = $value | ConvertFrom-Json }
    }
    function Invoke-Tool($exe,$argv,[switch]$Capture) {
      $script:code = 0
      if ($Capture) {
        if ($argv[0] -ne 'lsjson' -or $argv[1] -ne 'online:' -or '--exclude' -notin $argv) { throw 'Wrong listing' }
        if ('--hash' -notin $argv) {
          if ($scenario -eq 'sample empty') { return '[{"Path":"edited","Size":4}]' }
          return '[{"Path":"edited","Size":4},{"Path":"stable","Size":4}]'
        }
        if ($scenario -eq 'listing failure') { $script:code = 1 }
        if ($scenario -eq 'busy') { return "[{`"Path`":`"new$($state.calls)`",`"Size`":1}]" }
        return $listing
      }
      if ('--size-only' -in $argv) {
        if ($scenario -eq 'sample sizes') {
          if (!$state.sizes) {
            $storage["$report.missing"] = 'edited'
            $script:code = 1
          } elseif ($argv[-2] -eq '--exclude-from') { $state.excluded = $storage[$argv[-1]] }
        }
        $state.sizes = $true
        return
      }
      $state.calls++
      if ('--download' -notin $argv) { throw 'Expected download' }
      if ($scenario -like 'sample*') {
        if ('--exclude' -in $argv -or $argv[-2] -ne '--files-from-raw') { throw 'Wrong sample arguments' }
        $state.sample = $storage[$argv[-1]]
        if ($scenario -eq 'sample sizes') { return }
      }
      if ($state.calls -gt 1) {
        if ($argv[-2] -eq '--exclude-from') { $state.patterns = $storage[$argv[-1]] -split "`n" }
        if ($scenario -eq 'retry read error') { $script:code = 1; return }
        if ($scenario -notin 'busy','ghost stays') { return }
      }
      $script:code = 1
      if ($scenario -eq 'read error') { return }
      if ($scenario -eq 'busy') { $storage["$report.missing"] = "new$($state.calls)"; return }
      if ($scenario -like 'ghost*') { $storage["$report.missing"] = 'in neither list'; return }
      $storage["$report.differences"] = 'edited'
      if ($scenario -eq 'full') { $storage["$report.missing"] = 'folder/new [1]{a}*?\ file' }
      if ($scenario -eq 'mixed') {
        $storage["$report.missing"] = 'stable'
        $storage["$report.errors"] = 'unreadable'
      }
    }
    try { Invoke-WeeklyCheck $job 'inventory' }
    catch { $state.failure = "$_"; $state.reason = $run.result.reason }
  }
  Test-Case 'weekly check retries with only the changed and new paths excluded literally' {
    $state = @{}
    Invoke-TestCheck 'full' $state
    !$state.failure -and $state.calls -eq 2 -and $state.check.result -eq 'OK' -and
      $state.check.lateFiles -eq 2 -and $state.log.Count -eq 1 -and $state.patterns.Count -eq 2 -and
      '/edited' -cin $state.patterns -and '/folder/new \[1\]\{a\}\*\?\\ file' -cin $state.patterns
  }
  Test-Case 'confirmed differences take priority over late files and read errors' {
    $state = @{}
    Invoke-TestCheck 'mixed' $state
    $state.failure -like '*verification failed*DIFFERENCES' -and $state.reason -eq 'differences' -and
      $state.check.result -eq 'DIFFERENCES' -and $state.check.lateFiles -eq 1 -and $state.calls -eq 1
  }
  Test-Case 'read errors, failed listings and four changing rounds remain unchecked' {
    foreach ($scenario in 'read error','retry read error','listing failure','busy') {
      $state = @{}
      Invoke-TestCheck $scenario $state
      if (!$state.failure -or $state.check.result -ne 'NOT CHECKED' -or $state.reason) { return $false }
      if ($scenario -eq 'busy' -and ($state.calls -ne 4 -or $state.check.lateFiles -ne 4)) { return $false }
      if ($scenario -eq 'retry read error' -and $state.calls -ne 2) { return $false }
    }
    $true
  }
  Test-Case 'a path in neither list is checked again and never left out' {
    $state = @{}
    Invoke-TestCheck 'ghost gone' $state
    if ($state.failure -or $state.calls -ne 2 -or $state.patterns -or $state.check.result -ne 'OK' -or $state.check.lateFiles -ne 0) { return $false }
    $state = @{}
    Invoke-TestCheck 'ghost stays' $state
    $state.failure -and $state.calls -eq 4 -and !$state.patterns -and !$state.reason -and
      $state.check.result -eq 'NOT CHECKED' -and $state.check.lateFiles -eq 0
  }
  Test-Case 'sample omits files already deferred during the size check' {
    $state = @{}
    Invoke-TestCheck 'sample sizes' $state
    !$state.failure -and $state.excluded -ceq '/edited' -and $state.sample -ceq 'stable' -and $state.check.lateFiles -eq 1
  }
  Test-Case 'sample retries the remaining file and skips an empty retry' {
    $state = @{}
    Invoke-TestCheck 'sample' $state
    if ($state.failure -or !$state.sizes -or $state.calls -ne 2 -or $state.sample -cne 'stable' -or
        $state.check.sampleFiles -ne 1 -or $state.check.lateFiles -ne 1) { return $false }
    $state = @{}
    Invoke-TestCheck 'sample empty' $state
    !$state.failure -and $state.calls -eq 1 -and $state.check.sampleFiles -eq 0 -and $state.check.result -eq 'OK'
  }
  Test-Case 'weekly online check reads contents and retries failures' {
    function Read-Text($path) { if ($path -like '*check.json') { $state.saved } }
    function Save-Text($path,$value) { $state.saved = $value }
    function Set-Phase {}
    function Invoke-Tool($exe,$argv) { $state.calls++; $state.command = $argv -join ' '; $script:code = $result }
    $state = @{calls=0}; $now = Get-Date; $result = 1
    $job = @{src='online:';dst='target:';filter=@('--exclude','skip')}
    try { Invoke-WeeklyCheck $job 'inventory'; return $false } catch { if ($_ -notlike '*verification failed*') { throw } }
    $result = 0
    Invoke-WeeklyCheck $job 'inventory'
    Invoke-WeeklyCheck $job 'inventory'
    $state.calls -eq 2 -and $state.command -like 'check online: target: --one-way --download *--exclude skip'
  }
  Test-Case 'adoption retries only uncertain paths and saves inventory after both passes' {
    $config = @{copy=@{adoptExisting=$true; adoptedAt='2026-12-01T12:00:00Z'; transfers=1; checkers=3}}
    $job = @{name='online'; src='source:'; dst='target:'; filter=@()}
    $options = @('copy','source:','target:','--backup-dir','target:versions/test')
    $files = @{}
    $state = @{lists=0; uploads=0; interrupt=$true}
    function Read-Text($path) { $files[$path] }
    function Save-Text($path,$value) { $files[$path] = $value }
    function Invoke-Tool($exe,$argv,[switch]$Capture) {
      $script:code = 0
      if ($Capture) {
        if ($argv[1] -eq 'target:') { $state.lists++; return $listing }
        return '[{"Path":"same","Size":4,"ModTime":"2026-12-01T13:00:00+01:00","Hashes":{"md5":"a"}},
                 {"Path":"missing","Size":2,"ModTime":"2026-11-30T00:00:00Z"},
                 {"Path":"resized","Size":3,"ModTime":"2026-11-30T00:00:00Z"},
                 {"Path":"recent","Size":4,"ModTime":"2026-12-01T12:00:01Z"}]'
      }
      if (($argv -join ' ') -notlike '*--backup-dir target:versions/test --transfers 1 --checkers 3 --timeout 5m --retries 3 --low-level-retries 10*') { throw 'Wrong copy arguments' }
      if ('--ignore-times' -in $argv) {
        $state.uploads++
        if ($files['inventory.paths'] -cne "missing`nresized`nrecent") { throw 'Unexpected upload' }
        if ($state.interrupt) { throw 'Interrupted' }
      } elseif ('--size-only' -notin $argv) { throw 'Unexpected date comparison' }
    }
    foreach ($listing in '[]','invalid','[{"Path":"same"}]') {
      try { Invoke-ContentCopy $job $options 'inventory'; return $false } catch { if ($_ -notmatch 'listing|inventory') { throw } }
    }
    $listing = '[{"Path":"same","Size":4},{"Path":"resized","Size":7},{"Path":"recent","Size":4}]'
    try { Invoke-ContentCopy $job $options 'inventory'; return $false } catch { if ($_ -notmatch 'Interrupted') { throw } }
    if ($files.inventory) { return $false }
    $state.interrupt = $false
    $listing = '[{"Path":"same","Size":4},{"Path":"missing","Size":2},{"Path":"resized","Size":3},{"Path":"recent","Size":4}]'
    Invoke-ContentCopy $job $options 'inventory'
    Invoke-ContentCopy $job $options 'inventory'
    $state.uploads -eq 2 -and $state.lists -eq 5 -and $files['inventory.pending'] -eq '[]'
  }
  Test-Case 'followMovedFolders false copies only the profile folder' {
    $known = @{Documents='MyDocuments'}
    function Test-Path { $true }
    function Join-Path($parent,$name) { "X:\profile\$name" }  # Differs from where Windows says Documents is.
    $config = @{copy=@{followMovedFolders=$false}}
    $own = @(Get-ProfileFolders 'Documents')
    $config = @{copy=@{}}
    $both = @(Get-ProfileFolders 'Documents')
    $own.Count -eq 1 -and $own[0].name -eq 'Documents' -and $own[0].path -eq 'X:\profile\Documents' -and
      $both.Count -eq 2 -and $both[1].name -eq 'Documents-original'
  }
  Test-Case 'sample checks every size then finds a same-size difference within the byte limit' {
    $config = @{copy=@{check='sample';checkSampleBytes=4}}
    $state = @{}; $run = @{result=@{}}; $now = Get-Date
    function Set-Phase {}
    function Read-Text($path) {
      if ($path -eq 'inventory') { return '[{"Path":"changed","Size":4}]' }
      if ($path -like '*.differences') { $state.difference }
    }
    function Save-Text($path,$value) {
      if ($path -like '*.sample') { $state.sample = $value }
      elseif ($path -like '*check.json') { $state.saved = $value | ConvertFrom-Json }
    }
    function Invoke-Tool($exe,$argv,[switch]$Capture) {
      $script:code = 0
      if ($Capture) { return '[{"Path":"changed","Size":4},{"Path":"large","Size":5}]' }
      if (($argv -join ' ') -notlike '*--transfers 2 --checkers 4 --timeout 5m --retries 3 --low-level-retries 10*') { throw 'Missing limits' }
      if ('--size-only' -in $argv) { $state.sizes = '--exclude' -in $argv }
      elseif ($state.sizes -and '--download' -in $argv -and '--files-from-raw' -in $argv -and '--exclude' -notin $argv) {
        $state.difference = $state.sample
        $script:code = 1
      }
    }
    try { Invoke-WeeklyCheck @{src='a:';dst='b:';filter=@('--exclude','skip')} 'inventory'; return $false }
    catch { $state.difference -eq 'changed' -and $state.saved.kind -eq 'sample' -and $state.saved.result -eq 'DIFFERENCES' }
  }
  Test-Case 'passwordless repository refuses a password file' {
    function Test-Path($LiteralPath) { $present }
    $run = @{result=@{}}
    $config = @{noPassword=$true}
    $present = $false
    if ((Get-RepositoryOptions) -ne '--insecure-no-password') { return $false }
    $present = $true
    try { Get-RepositoryOptions; $false } catch { $_ -like '*password.txt*' }
  }
  Test-Case 'release the display and system after a failed backup' {
    $calls = [Collections.Generic.List[long]]::new()
    function Set-Awake($flags) { $calls.Add($flags) }
    function Invoke-CopyBackup { throw 'test failure' }
    $isCloud = $true
    try { Invoke-AwakeBackup; $false } catch { $_ -like '*test failure*' -and ($calls -join ',') -eq '2147483651,2147483648' }
  }
  Test-Case 'locked files carry their dates across sets and warn after seven days' {
    function Test-SkippedFile { !$directory }
    $previous = @{skipped=@(@{set='windows';path='C:\busy';since='2026-12-01T12:00:00Z'})}
    $currentSkips = @{}
    $run = @{started='2026-12-08T11:00:00Z';run_id='2026-12-08_110000';result=@{summaries=0}}
    function Invoke-Tool($exe,$argv,[switch]$Summary) {
      $script:code = 3
      Read-SnapshotLine '{"message_type":"error","during":"archival","item":"C:\\busy","error":{"message":"open C:\\busy: The process cannot access the file because it is being used by another process."}}'
      if ($mixed) { Read-SnapshotLine '{"message_type":"error","during":"archival","item":"other","error":{"message":"Access is denied."}}' }
      Read-SnapshotLine '{"message_type":"summary","files_new":1}'
      Read-SnapshotLine '{"message_type":"exit_error","code":3}'
    }
    $mixed = $true
    if (Invoke-SnapshotSet 'windows' 'fake' @()) { return $false }
    $mixed = $false
    $directory = $true
    if (Invoke-SnapshotSet 'windows' 'fake' @()) { return $false }
    $directory = $false
    foreach ($set in 'windows','wsl','restic') {
      if (!(Invoke-SnapshotSet $set 'fake' @())) { return $false }
    }
    function Save-State {}
    function Get-BackupTaskRunning { $false }
    function Get-Date { ([datetimeoffset]$time).LocalDateTime }
    function Read-Text($path) { if ($path -eq $statusPath) { $run | ConvertTo-Json -Depth 5 } }
    $time = '2026-12-08T11:59:59Z'
    Finish-Record 'ok' -Daily
    $s = Get-Status
    if ($s.State -ne 'ok' -or $s.Skipped -ne 3 -or $s.SkipAttention) { return $false }
    $time = '2026-12-08T12:00:00Z'
    if (!(Get-Status).SkipAttention) { return $false }
    $currentSkips.Clear()
    Finish-Record 'ok' -Daily
    (Get-Status).Skipped -eq 0
  }
  Test-Case 'retention waits while a file has been locked for seven days' {
    $config = @{weeklyRetention=$true}
    $box = $null; $lud = $null
    function Require-Tool {}
    function Set-Phase {}
    function Get-IncludedPaths { 'C:\Docs' }
    function Save-Text {}
    function Log {}
    function Measure-RepositoryUsage {}
    function Add-VerifiedLine {}
    function Test-SkippedFile { $true }
    function Update-Retention { $run.pruned = $true }
    function Invoke-Tool {
      $script:code = 3
      Read-SnapshotLine '{"message_type":"error","item":"busy","during":"archival","error":{"message":"file is in use"}}'
      $run.result.summaries++
    }
    foreach ($days in 6,7) {
      $currentSkips = @{}
      $previous = @{skipped=@(@{set='windows'; path='busy'; since=(Get-Date).AddDays(-$days).AddMinutes(-1).ToString('o')})}
      $run = @{started=(Get-Date).ToString('o'); result=@{missing=0; summaries=0}}
      Invoke-SnapshotBackup
      if ([bool]$run.pruned -ne ($days -eq 6)) { return $false }
    }
    $true
  }
  Test-Case 'adoptedAt refuses a date in the future' {
    $settings = Read-Settings $configPath
    $settings.copy | Add-Member -NotePropertyName adoptedAt -NotePropertyValue (Get-Date).AddMinutes(-5).ToString('o')
    Confirm-Settings $settings
    $settings.copy.adoptedAt = (Get-Date).AddMinutes(5).ToString('o')
    try { Confirm-Settings $settings; $false } catch { "$_" -like '*adoptedAt*future*' -or "$_" -like '*adoptedAt*toekomst*' }
  }
  Test-Case 'new settings reject mistakes in either language' {
    foreach ($language in 'nl','en') {
      foreach ($field in 'transfers','checkers','checkSampleBytes','adoptExisting','followMovedFolders','adoptedAt','check','noPassword') {
        $settings = Read-Settings $configPath
        $settings.language = $language
        $target = if ($field -eq 'noPassword') { $settings } else { $settings.copy }
        $target | Add-Member -NotePropertyName $field -NotePropertyValue 'bad'
        try { Confirm-Settings $settings; return $false } catch { if ("$_" -notlike "*$field*") { throw } }
      }
    }
    $true
  }
  Test-Case 'same size replacements force a copy for both sources' {
    function Invoke-Tool($exe,$argv,[switch]$Capture) {
      $script:code = 0
      if ($Capture) { return '[{"Path":"a","Size":4,"Hashes":{"md5":"new"}}]' }
      if ('--ignore-times' -in $argv) { $seen.Add($argv[1]) }
    }
    function Read-Text { '[{"Path":"a","Size":4,"Hashes":{"md5":"old"}}]' }
    function Save-Text($path,$value) { if ($value -eq 'a') { $seen.Add('a') } }
    $seen = [Collections.Generic.List[string]]::new()
    foreach ($src in 'online:','local') {
      Invoke-ContentCopy @{src=$src;filter=@();local=($src -eq 'local')} @('copy',$src,'target') 'inventory'
    }
    ($seen -join ',') -eq 'a,online:,a,local'
  }
  Test-Case 'copy archives replacements, snapshots local folders and verifies success' {
    function Invoke-WeeklyCheck($job,$inventory) {
      if (!$inventory -or $inventory -ne $run.onlineInventory) { throw 'Wrong online inventory' }
    }
    function Invoke-ContentCopy($job,$options,$inventory) {
      if (!$job.local) { $run.onlineInventory = $inventory }
      Invoke-Tool $rc $options
    }
    function Initialize-Cloud {}
    function Get-ProfileFolders($name) { @{name=$name; path=$name} }
    function Set-Phase($phase) { $run.phase = $phase }
    function Save-Text($path,$value) { $run.saved = $value }
    function Publish-Line($path,$value) { $run.published = "$path $value" }
    function Add-VerifiedLine {}
    function Log($message) { throw $message }
    function Invoke-Tool($exe,$argv,[switch]$Capture,[switch]$Summary) {
      $script:code = 0
      $commands.Add(($argv -join ' '))
      if ($Capture) { return '{"bytes":100}' }
      if ($Summary) { $run.result.summaries++ }
    }
    $commands = [Collections.Generic.List[string]]::new()
    $run = @{result=@{summaries=0}; started='start'}
    $repositoryOptions = @('--insecure-no-password')
    $stamp = 'example'
    Invoke-CopyBackup
    $commands.Count -eq 5 -and $commands[0] -like 'copy source: destination:online --backup-dir destination:versions/example/online *' -and
      $commands[3] -like 'backup * --insecure-no-password -- Documents Pictures' -and $commands[4] -eq 'size destination: --json' -and
      $run.published -eq 'destination:status/last-run.txt example OK' -and $run.saved -eq 'start'
  }
  Test-Case 'Windows alone requires a summary and never prunes after a failed backup' {
    function Require-Tool {}
    function Set-Phase($phase) { $run.phase = $phase }
    function Get-IncludedPaths { 'Documents' }
    function Save-Text {}
    function Log {}
    function Measure-RepositoryUsage {}
    function Add-VerifiedLine {}
    function Update-Retention { $run.pruned = $true }
    function Invoke-Tool($exe,$argv,[switch]$Summary) {
      $script:code = $exitCode
      if ($Summary) { $run.result.summaries = $count }
    }
    $config = @{weeklyRetention=$true}
    $run = @{result=@{}}
    $exitCode = 3
    $count = 1
    try { Invoke-SnapshotBackup; return $false } catch { if ($_ -notlike '*incomplete*') { throw } }
    $exitCode = 0
    $count = 0
    try { Invoke-SnapshotBackup; return $false } catch { if ($_ -notlike '*Missing backup summary*') { throw } }
    if ($run.pruned) { return $false }
    $count = 1
    Invoke-SnapshotBackup
    $run.pruned -and $run.phase -eq 'finishing'
  }
  $dailyHours = @(7,13,19)
  $script:testBusy = $true
  Test-Case 'cleanup requires success and every current file' {
    if (Test-VersionRemoval 'run' @('run') @(@{Path='online/a'}) @('online/a')) { return $false }
    $files = @(@{Path='online-changed/a'},@{Path='folders/Documents/b'})
    $current = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    [void]$current.Add('online/a')
    if (Test-VersionRemoval '2026-12-17_110000' @('2026-12-17_110000') $files $current) { return $false }
    [void]$current.Add('folders/Documents/b')
    if (Test-VersionRemoval '2026-12-17_110000' @('other') $files $current) { return $false }
    Test-VersionRemoval '2026-12-17_110000' @('2026-12-17_110000') $files $current
  }
  Test-Case 'retention always keeps the newest snapshots of every set' {
    $list = foreach ($n in 1..8) {
      foreach ($tag in 'windows','wsl') {
        @{id=('{0:x64}' -f ($n * 16 + $tag.Length)); hostname='device'; tags=@('device',$tag); time=([datetime]'2026-01-01').AddDays($n).ToString('o')}
      }
    }
    $gone = @(Get-ExpiredSnapshots $list ([datetime]'2027-01-01') 5)
    if ($gone.Count -ne 6) { return $false }
    if (@(Get-ExpiredSnapshots $list ([datetime]'2026-01-03T12:00:00') 5).Count -ne 4) { return $false }
    try { Get-ExpiredSnapshots @(@{id='x'; time='2026-01-01'}) ([datetime]'2027-01-01') 5; $false } catch { $true }
  }
  Test-Case 'schedule gates retries and honors the configured interval' {
    $time = [datetime]'2026-12-17T11:00:00'
    if (Test-BackupDue $time $time.AddHours(-7) 'ok') { return $false }
    if (!(Test-BackupDue $time $time.AddHours(-8) 'ok')) { return $false }
    $intervalHours = 0
    $dailyHours = @(5,11)
    if (Test-BackupDue $time $time.AddHours(-6) 'ok') { return $false }
    if (Test-BackupDue $time.AddHours(1) $null 'failed') { return $false }
    Test-BackupDue $time $null 'failed'
  }
  Test-Case 'interrupted runs retry at the next trigger' {
    function Get-Date { [datetime]'2026-12-17T11:00:00' }
    $s = @{State='unfinished'; Anchor=(Get-Date).AddHours(-1); LastOk=(Get-Date)}
    if ((Next-Backup $s) -ne (Get-Date).AddHours(1)) { return $false }
    $intervalHours = 0
    (Next-Backup $s) -eq (Get-Date).AddHours(2)
  }
  Test-Case 'stopped first run uses retained checkpoint without tray history' {
    function Get-Date { [datetime]'2026-12-17T11:00:00' }
    function Read-Text($path) {
      if ($path -eq $statusPath) {
        '{"state":"stopped","run_id":"2026-12-17_110000","started":"2026-12-17T11:00:00","finished":"2026-12-17T11:00:00","checkpoint":"2026-12-17T10:00:00"}'
      }
    }
    function Get-BackupTaskRunning { $false }
    $s = Get-Status
    if ((Next-Backup $s) -ne (Get-Date).AddHours(7)) { return $false }
    $intervalHours = 0
    (Next-Backup $s) -eq (Get-Date).Date.AddDays(1).AddHours(7)
  }
  Test-Case 'busy task after interruption' {
    function Test-RunOwner($record) { return $false }
    $s = Get-Status
    $s.State -eq 'starting' -and $s.Unfinished -and !$s.Id
  }
  Test-Case 'reading waits while a file is being replaced' {
    $path = "$env:TEMP\backup-read-$([guid]::NewGuid()).txt"
    [IO.File]::WriteAllText($path,'whole')
    $lock = [IO.File]::Open($path,'Open','ReadWrite','None')
    $release = [PowerShell]::Create().AddScript('param($lock) Start-Sleep -Milliseconds 80; $lock.Dispose()').AddArgument($lock)
    try {
      $pending = $release.BeginInvoke()
      $text = Read-Text $path
      [void]$release.EndInvoke($pending)
      $text -ceq 'whole'
    } finally { $lock.Dispose(); $release.Dispose(); [IO.File]::Delete($path) }
  }
  Test-Case 'status.json' {
    function Test-RunOwner($record) { return $true }
    $s = Get-Status
    $s.State -eq 'running' -and $s.Copy -and $s.Id -eq '2026-12-17_130000'
  }
  Test-Case 'check.json without backup' {
    $statusPath = Join-Path $LogDir 'absent.json'
    $script:testBusy = $false
    $s = Get-Status
    $s.State -eq 'check' -and $s.CheckId -eq '2026-12-16T21:15:00+01:00'
  }
  Test-Case 'busy task with a previous success' {
    function Read-Text($path) {
      if ($path -eq $statusPath) { '{"state":"ok","run_id":"2026-12-16_190000","finished":"2026-12-16T19:24:00+01:00"}' }
    }
    $script:testBusy = $true
    (Get-Status).State -eq 'starting'
  }
  Test-Case 'confirmed stop after a success' {
    function Read-Text($path) {
      if ($path -eq $statusPath) {
        '{"state":"stopped","run_id":"2026-12-17_130000","started":"2026-12-17T13:00:00+01:00","finished":"2026-12-17T13:10:00+01:00","last_ok":"2026-12-16T19:24:00+01:00"}'
      }
    }
    $script:testBusy = $false
    (Get-Status).State -eq 'stopped'
  }
  Test-Case 'overdue without a record' {
    function Read-Text($path) { return }
    $script:testBusy = $false
    $script:firstSeen = (Get-Date).AddDays(-4)
    (Get-Status).State -eq 'old'
  }
  Test-Case 'rclone stats and copied file' {
    $record = Read-Text $statusPath | ConvertFrom-Json
    $record.log = Join-Path $LogDir "$($record.run_id).log"
    $s = @{}
    Read-Progress $record $s
    Read-Progress $record $s
    $s.Percent -eq 25 -and $s.Eta -eq '90001' -and $s.Files[0] -eq 'Documents/notes.txt' -and
      $s.Files[1] -eq 'Pictures/Summer & sea.jpg' -and $s.TotalGB -eq (4.0).ToString('0.0')
  }
  Test-Case 'restic status' {
    $id = '2026-12-17_140000'
    $s = @{}
    Read-Progress @{run_id=$id;log=(Join-Path $LogDir "$id.log");phase='windows';offset=0} $s
    $s.Percent -eq 50 -and $s.Eta -eq '60' -and $s.Files[0] -eq 'report.pdf' -and
      $s.DoneGB -eq (1.0).ToString('0.0')
  }
  function Read-Capture($id) {
    $LogDir = Join-Path $LogDir 'real'
    $s = @{}
    Read-Progress @{run_id=$id;log=(Join-Path $LogDir "$id.log");phase='sample';offset=0} $s
    return $s
  }
  Test-Case 'captured empty copy' {
    $s = Read-Capture 'rclone-json'
    $tail.stats.checks -eq 3 -and $tail.stats.errors -eq 0 -and $s.Percent -eq -1 -and !$s.Eta
  }
  Test-Case 'captured copy retries' {
    $s = Read-Capture 'rclone-json-transfer'
    $tail.lastError -like 'Attempt 3/3*' -and $tail.stats.errors -eq 1 -and
      $tail.stats.lastError -eq 'directory not found' -and !$s.Files.Count -and !$s.Eta -and $s.Percent -eq -1
  }
  Test-Case 'captured restic initial status with BOM' {
    $s = Read-Capture 'restic-json'
    $s.Percent -eq 0 -and $s.DoneGB -eq (0.0).ToString('0.0') -and !$s.Eta
  }
  Test-Case 'an absurd first estimate is not shown' {
    Set-Progress 350 80000000000 21531634929 @()
    if ($tail.eta -ne '') { return $false }
    Set-Progress 40000000000 80000000000 172800 @()
    $tail.eta -eq '172800' -and (Format-Eta $tail.eta) -like '48 *'
  }
  Test-Case 'Windows process creation time matches owner ticks' {
    Test-RunOwner @{owner=$PID; owner_start=(Get-Process -Id $PID).StartTime.ToUniversalTime().Ticks.ToString()}
  }
  Test-Case '18 December elevated run, phase offsets and completion' {
    $dutch = $false
    $W = @{StepGames='Games'; StepWait='Wait'; StepWindows='Windows'; StepWsl='WSL'}
    $LogDir = Join-Path $LogDir 'real'
    $id = '2026-12-18_000349'
    $script:testBusy = $true
    function Get-Date { [datetime]'2026-12-18T00:08:00+01:00' }
    function Get-Process { @{StartTime=$null} }
    function Get-CimInstance {
      @{Name='powershell.exe'; CreationDate=[datetime]::new(639331454288221580,[DateTimeKind]::Utc)}
    }
    $sample = @{run_id=$id; state='running'; started='2026-12-18T00:03:49.3101335+01:00'
      owner=35796; owner_start='639331454288221588'; log=(Join-Path $LogDir "$id.log")}
    function Read-Text($path) { if ($path -eq $statusPath) { $sample | ConvertTo-Json } }
    foreach ($phase in 'games','wait','windows','wsl','finishing') {
      $sample.phase = $phase
      $sample.offset = @{games=80; wait=169; windows=432; wsl=1344; finishing=1935}[$phase]
      $s = Get-Status
      if ($phase -eq 'finishing') { if ($s.State -ne 'cleanup') { return $false }; continue }
      if ($s.State -ne 'running' -or $s.Step -ne $phase -or $s.Unfinished) { throw "Wrong phase $phase" }
      if ($phase -eq 'windows' -and ($s.Percent -ne 59 -or $s.Eta -ne '41')) { return $false }
      if ($phase -eq 'wsl' -and $s.Percent -ne -1) { return $false }
    }
    $sample.owner_start = '639331454288221600'
    if (Test-RunOwner $sample) { return $false }
    $script:testBusy = $false
    $sample.state = 'ok'
    $sample.finished = $sample.last_ok = '2026-12-18T00:07:17.4459715+01:00'
    $sample.result = @{new=25678; changed=6336}
    $s = Get-Status
    $s.State -eq 'ok' -and $s.New -eq 25678 -and $s.Changed -eq 6336
  }
  Test-Case 'only the overdue reminder is sent' {
    function Send-Reminder($id) { $id }
    function Get-Date { [datetime]'2026-12-18T10:00:00' }
    $s = @{State='failed'; CheckId='check'; FullPct=90; LastOk=(Get-Date).AddDays(-2)}
    if (@(Notify $s).Count) { return $false }
    $s.State='unfinished'; $s.LastOk=(Get-Date).AddDays(-3)
    (@(Notify $s) -join ',') -eq 'old 2026-12-18'
  }
  Test-Case 'SFTP pack listing uses bytes and rejects incomplete rows' {
    $name = 'a' * 64
    foreach ($links in '1','?') {
      if ((Get-PackBytes "-rw-------    $links 101      101      67000000 Dec 18 00:01 data/aa/$name") -ne 67000000) { return $false }
    }
    try { Get-PackBytes 'incomplete'; return $false } catch { $_.Exception.Message -eq 'Unexpected SFTP data listing' }
  }
  Test-Case 'only current successful measurements count toward the cloud warning' {
    $script:testBusy = $false
    function Get-Date { [datetime]'2026-12-18T10:00:00' }
    function Read-Text($path) {
      if ($path -eq $statusPath) {
        '{"state":"ok","run_id":"2026-12-18_080000","started":"2026-12-18T08:00:00","finished":"2026-12-18T09:00:00","last_ok":"2026-12-18T09:00:00"}'
      } elseif ($path -eq $usagePath) { "810000000000 $measurement" }
    }
    $measurement='2026-12-18T08:55:00'
    if ((Get-Status).State -ne 'full') { return $false }
    $quota=$null
    $s=Get-Status
    if ($s.State -ne 'ok' -or $s.UsedBytes -ne 810000000000 -or $s.FullPct) { return $false }
    $measurement='2026-12-18T07:55:00'
    $null -eq (Get-Status).UsedBytes
  }
  Test-Case 'storage uses the configured capacity independently of language' {
    $dutch = $false
    $s = @{UsedBytes=225000000000}
    if ((Format-StorageBytes 4000000) -ne '4 MB') { return $false }
    $quota = 5000000000000
    if ((Format-Usage $s) -ne 'Used 225 GB of 5 TB') { return $false }
    $quota = $null
    (Format-Usage $s) -eq "Used: 225 GB (this backup's data)" -and (Format-Usage @{}) -eq "Used: unknown (this backup's data)"
  }
  Test-Case 'snapshot example has no assumed capacity' {
    $example = Read-Settings (Join-Path $PSScriptRoot '..\examples\snapshot.json')
    !$example.copy -and $example.boxBytes -eq 'unknown' -and $example.sources.Count -eq 1
  }
  Test-Case 'snapshot lists preserve literal paths and include redirected folders' {
    $config = Read-Settings (Join-Path $PSScriptRoot '..\examples\snapshot-wsl.json')
    $base = $config.dataDirectory
    $run = @{result=@{missing=0}}
    function Get-Content($LiteralPath,$Encoding,$ErrorAction) {
      if ($LiteralPath -ne "$base\include.txt" -or $Encoding -ne 'UTF8' -or $ErrorAction -ne 'Stop') { throw 'Wrong list settings' }
      '  # ignored', ' ', " $HOME\Documents ", 'C:\%TEMP%[1]', 'C:\absent'
    }
    function Test-Path($LiteralPath) { $LiteralPath -ne 'C:\absent' }
    function Get-ProfileFolders { @{path="$HOME\Documents"}; @{path='D:\Docs'} }
    function Log {}
    $paths = @(Get-IncludedPaths)
    $run.result.missing -eq 1 -and ($paths -join ',') -eq "$HOME\Documents,D:\Docs,C:\%TEMP%[1]"
  }
  Test-Case 'reject ambiguous lists, copy lists and paths outside the data directory' {
    foreach ($file in 'snapshot.json','copy.json') {
      $settings = Read-Settings (Join-Path $PSScriptRoot "..\examples\$file")
      $settings | Add-Member -NotePropertyName includeFile -NotePropertyValue 'include.txt'
      try { Confirm-Settings $settings; return $false } catch { if ($_ -notlike '*includeFile*') { throw } }
    }
    $settings = Read-Settings (Join-Path $PSScriptRoot '..\examples\snapshot-wsl.json')
    $settings.includeFile = '..\list.txt'
    try { Confirm-Settings $settings; return $false } catch { $_ -like '*includeFile*' }
  }
  Test-Case 'two sets require all listed paths and one successful summary each before retention' {
    $config = Read-Settings (Join-Path $PSScriptRoot '..\examples\snapshot-wsl.json')
    $config.weeklyRetention = $true  # Retention is mocked below.
    $lud = $config.gameBackup
    $box = $null
    function Ludusavi { $run.games = $true; 'done' }
    function Require-Tool {}
    function Set-Phase($phase) { $run.phase = $phase }
    function Get-IncludedPaths { if (!$run.games) { throw 'Expected game backup first' }; 'C:\Docs' }
    function Save-Text {}
    function Log {}
    function Measure-RepositoryUsage {}
    function Add-VerifiedLine {}
    function Update-Retention { $run.pruned = $true }
    function Invoke-Tool($exe,$argv,[switch]$Summary) {
      $script:code = 0
      if ($run.phase -eq 'wsl' -and $case -eq 'failed') { $script:code = 3 }
      if ($case -eq 'locked') {
        $script:code = 3
        Read-SnapshotLine '{"message_type":"error","item":"busy","during":"archival","error":{"message":"file is in use"}}'
      }
      if ($case -eq 'duplicate') {
        if ($run.phase -eq 'wsl') { $run.result.summaries += 2 }
      } else { $run.result.summaries++ }
    }
    function Test-SkippedFile { $true }
    $currentSkips = @{}
    foreach ($case in 'failed','missing','duplicate','success','locked') {
      $run = @{started=(Get-Date).ToString('o'); result=@{missing=[int]($case -eq 'missing'); summaries=0}}
      try { Invoke-SnapshotBackup } catch {
        if ($case -in 'success','locked' -or $_ -notmatch 'incomplete|Missing backup summary') { throw }
      }
      if ($null -eq $run.result.wsl -or [bool]$run.pruned -ne ($case -in 'success','locked')) { return $false }
    }
    $true
  }
  Test-Case 'reject ambiguous schedules and string retention flags' {
    $settings = Read-Settings $configPath
    $settings.schedule | Add-Member -NotePropertyName dailyHours -NotePropertyValue @(6,18)
    try { Confirm-Settings $settings; return $false }
    catch { if ($_ -notlike '*one schedule*') { throw } }
    $settings = Read-Settings $configPath
    $settings | Add-Member -NotePropertyName weeklyRetention -NotePropertyValue 'false'
    try { Confirm-Settings $settings; return $false }
    catch { $_ -like '*weeklyRetention*' }
  }
  Test-Case 'disabled reminders' {
    function Send-Reminder { throw 'Unexpected reminder' }
    $config = @{notifications=@{reminders=$false}}
    @(Notify @{State='old'; LastOk=(Get-Date).AddDays(-10)}).Count -eq 0
  }
  Test-Case 'failure describes the failed set without exposing log text' {
    $dutch = $false
    $reason = Get-FailureKind 'connection refused at private-host'
    $text = Format-Failure @{result=@{reason=$reason; windows=1}}
    $text -match 'connect' -and $text -notmatch 'private-host' -and
      (Format-Failure @{result=@{windows=0; wsl=3}}) -match 'WSL.*3'
  }
  Test-Case 'stop preserves the checkpoint and lets the next run advance' {
    $run = @{started='first'; phase='windows'; state='running'}
    $previous = @{last_ok='previous'}
    $initialCheckpoint = 'previous'
    $log = Join-Path $LogDir '2026-12-17_140000.log'
    function Read-Text { 'first' }
    function Save-State { $run.saved = $run.state }
    try { Set-Phase 'wsl'; return $false }
    catch [OperationCanceledException] { Finish-Record 'stopped' }
    if ($run.saved -ne 'stopped' -or $run.checkpoint -ne 'previous' -or !$run.finished) { return $false }
    $run = @{started='second'; state='running'; phase='starting'}
    Set-Phase 'windows'
    $run.saved -eq 'running' -and $run.phase -eq 'windows'
  }
  Test-Case 'Dutch copy failure and box usage' {
    $dutch = $true
    $s = @{UsedBytes=800000000000; UsageDate=(Get-Date)}
    (Format-Failure @{result=@{device=5}}) -match 'Lokale mappen.*5' -and
      (Format-Usage $s) -eq 'Gebruikt 800 GB van 1 TB'
  }
  # Runs a test on a copy of the app in a temporary folder, with its own key and a release that is made up on the spot.
  function Use-TestApp([scriptblock]$test) {
    $dir = New-PrivateFolder
    $AppRoot = "$dir\app"
    $appVersion = '1.0.0'
    $updateKey = "$dir\key.xml"
    $rsa = [Security.Cryptography.RSACryptoServiceProvider]::new(3072)
    $rsa.PersistKeyInCsp = $false
    $state = @{busy=$false; messages=[Collections.Generic.List[string]]::new()}
    $update = @{phase=''; offer='1.0.1'; day=''; waiting=$false}
    $files = [ordered]@{
      'src/version.txt' = '1.0.1'
      'src/backup.ps1' = 'param([switch]$Force,$AppRoot) [IO.File]::WriteAllText("$AppRoot\ran.txt","new $Force"); exit 7'
      'src/tray.ps1' = 'param([switch]$SelfTest,$AppRoot,$ReadyEvent) if ($SelfTest) { "PASS new"; exit 0 }
        [void][Threading.EventWaitHandle]::OpenExisting($ReadyEvent).Set(); Start-Sleep 60'
    }
    function Get-Download($url) {
      if ($url -like '*.sig') { return ,$rsa.SignData($state.package,'SHA256') }
      Add-Type -AssemblyName System.IO.Compression
      $memory = [IO.MemoryStream]::new()
      $zip = [IO.Compression.ZipArchive]::new($memory,'Create')
      foreach ($name in $files.Keys) {
        $writer = [IO.StreamWriter]::new($zip.CreateEntry($name).Open())
        $writer.Write($files[$name])
        $writer.Dispose()
      }
      $zip.Dispose()
      $state.package = $memory.ToArray()
      $sent = $state.package.Clone()
      if ($state.change) { $sent[$sent.Length / 2] = $sent[$sent.Length / 2] -bxor 1 }
      return ,$sent
    }
    function Get-Status { @{Busy=$state.busy} }
    function Write-Err($message) { $state.error = $message }
    function Show-RequestMessage($message) { $state.messages.Add($message) }
    function Show-Balloon($title) { $state.messages.Add($title) }
    function Send-Reminder {}
    function Suspend-Tray { $state.messages.Add('suspend') }
    function Resume-Tray { $state.messages.Add('resume') }
    function Exit-Tray { $state.messages.Add('exit') }
    function Start-UpdateJob($phase,$arguments) {
      Save-Update ($arguments -split ' ')[1]
      $update.phase = $phase
      $update.job = @{Process=@{HasExited=$true; ExitCode=0}; Reply=[Threading.Tasks.Task]::FromResult([string]'ready')}
    }
    function Get-AppFiles { (Get-ChildItem -LiteralPath $AppRoot -File | Get-FileHash | ForEach-Object { "$($_.Path) $($_.Hash)" }) -join "`n" }
    # The update stops at this step, every file of the app is unchanged and the app still starts the old version.
    function Test-Refused($step,$reason,$new='1.0.1') {
      $before = Get-AppFiles
      try { Save-Update $new; return $false } catch { if ("$_" -notlike "*$reason*") { throw } }
      $updateStep -eq $step -and (Get-AppFiles) -ceq $before -and !(& "$AppRoot\installed-version.ps1")
    }
    try {
      [void][IO.Directory]::CreateDirectory($AppRoot)
      Copy-Item -Path "$PSScriptRoot\*" -Include *.ps1 -Destination $AppRoot
      [IO.File]::WriteAllText("$AppRoot\version.txt",$appVersion)
      [IO.File]::WriteAllText("$AppRoot\config.local.json",'{}')
      [IO.File]::WriteAllText($updateKey,$rsa.ToXmlString($false))
      & $test
    } finally { $rsa.Dispose(); [IO.Directory]::Delete($dir,$true) }
  }
  Test-Case 'update refuses a wrong signature, a changed zip and a missing key' {
    Use-TestApp {
      $state.change = $true
      if (!(Test-Refused 'check' 'signature is wrong')) { return $false }
      $state.change = $false
      $other = [Security.Cryptography.RSACryptoServiceProvider]::new(3072)
      [IO.File]::WriteAllText($updateKey,$other.ToXmlString($false))
      $other.Dispose()
      if (!(Test-Refused 'check' 'signature is wrong')) { return $false }
      [IO.File]::WriteAllText($updateKey,'PLACEHOLDER')
      Test-Refused 'check' 'No update key'
    }
  }
  Test-Case 'update refuses older, equal and mislabelled versions' {
    Use-TestApp {
      foreach ($old in '0.9.0','1.0.0') {
        $files['src/version.txt'] = $old
        if (!(Test-Refused 'check' 'not newer' $old)) { return $false }
      }
      Test-Refused 'check' 'Expected version 1.0.1, found 1.0.0'
    }
  }
  Test-Case 'update refuses path tricks in the zip' {
    Use-TestApp {
      foreach ($name in '../evil.txt','src/../../evil.txt','/evil.txt','//server/evil.txt','C:/evil.txt','src\evil.txt','src/a.txt:evil','src/evil.txt.','src/') {
        $files[$name] = 'evil'
        if (!(Test-Refused 'check' 'Unsafe path')) { return $false }
        $files.Remove($name)
      }
      $true
    }
  }
  Test-Case 'update waits for a running backup and is offered again' {
    Use-TestApp {
      function Start-UpdateJob { $state.messages.Add('started') }
      $ReadyEvent = ''
      $config = @{updates=@{check=$true}}
      $update.day = (Get-Date).ToString('yyyy-MM-dd')
      $state.busy = $true
      Request-Update
      Show-Update @{Busy=$true}
      if (($state.messages -join '|') -cne $W.UpdateBusy) { return $false }
      Show-Update @{Busy=$false}
      Show-Update @{Busy=$false}
      $state.busy = $false
      Request-Update
      ($state.messages -join '|') -ceq "$($W.UpdateBusy)|$($W.UpdateAgain)|started|$($W.Updating -f '1.0.1')"
    }
  }
  Test-Case 'update stops when the new version fails its own self-test' {
    Use-TestApp {
      $files['src/tray.ps1'] = '"PASS one"; "FAIL two"; exit 1'
      if (!(Test-Refused 'test' 'FAIL two')) { return $false }
      Stop-Update $updateStep 'detail'
      $state.messages[0] -ceq $W.UpdateBroken
    }
  }
  Test-Case 'update that breaks off halfway never counts and can be repeated' {
    Use-TestApp {
      $write = ${function:Write-Flushed}
      # The app starts the old version after every single file that is written.
      function Write-Flushed($path,$bytes) {
        if ($path -like "$AppRoot\*" -and $state.left-- -eq 0) { throw 'disk full' }
        & $write $path $bytes
        if (& "$AppRoot\installed-version.ps1") { throw 'Incomplete version in use' }
        $state.written++
      }
      foreach ($count in 0..2) {
        $state.left = $count
        if (!(Test-Refused 'install' 'disk full')) { return $false }
      }
      $state.left = 99
      Save-Update '1.0.1'
      $state.written -eq 18 -and !(& "$AppRoot\installed-version.ps1") -and @([IO.Directory]::GetDirectories("$AppRoot\versions")).Count -eq 1
    }
  }
  Test-Case 'update replaces a damaged leftover but never a confirmed version' {
    Use-TestApp {
      $script = "$AppRoot\versions\1.0.1\src\backup.ps1"
      [void][IO.Directory]::CreateDirectory((Split-Path $script))
      [IO.File]::WriteAllText($script,'damaged')
      [IO.File]::WriteAllText("$AppRoot\versions\1.0.1\extra.ps1",'old')
      Save-Update '1.0.1'
      if ([IO.File]::ReadAllText($script) -cne $files['src/backup.ps1']) { return $false }
      if ((Get-ChildItem -LiteralPath "$AppRoot\versions" -Recurse -File).Count -ne $files.Count) { return $false }
      [IO.File]::Create("$AppRoot\versions\1.0.1\confirmed.txt").Dispose()
      [IO.File]::WriteAllText($script,'in use')
      Save-Update '1.0.1'
      [IO.File]::ReadAllText($script) -ceq 'in use'
    }
  }
  Test-Case 'volumeSnapshot switches updates off whatever updates.check says' {
    Use-TestApp {
      function Start-UpdateJob { throw 'Unexpected update check' }
      function Send-Reminder { throw 'Unexpected offer' }
      function Get-Download { throw 'Unexpected download' }
      $ReadyEvent = ''
      $config = @{volumeSnapshot=$true; updates=@{check=$true; repository='owner/name'}}
      Show-Update @{Busy=$false}
      Test-Refused 'install' 'volumeSnapshot'
    }
  }
  Test-Case 'good update from start to finish' {
    Use-TestApp {
      $before = Get-AppFiles
      [void][IO.Directory]::CreateDirectory("$AppRoot\versions\0.9.0")
      Request-Update
      Step-Update
      $new = $update.job.Process
      try {
        for ($i = 0; $i -lt 300 -and !$update.ready.WaitOne(100); $i++) {}
        if (& "$AppRoot\installed-version.ps1") { throw 'Counted before the new tray confirmed' }
        Step-Update
      } finally { $new.Kill(); $new.WaitForExit() }
      if ((& "$AppRoot\installed-version.ps1") -ne "$AppRoot\versions\1.0.1\src") { return $false }
      if ((Get-AppFiles) -cne $before) { return $false }
      # The scheduled task still starts the old path. That runs the new version, with its settings and exit code.
      $backup = (Start-Hidden "`"$AppRoot\backup.ps1`" -Force").Process
      $backup.WaitForExit()
      if ($backup.ExitCode -ne 7 -or [IO.File]::ReadAllText("$AppRoot\ran.txt") -cne 'new True') { return $false }
      if ([IO.Directory]::Exists("$AppRoot\versions\0.9.0")) { return $false }
      [IO.File]::WriteAllText("$AppRoot\version.txt",'1.0.2') # newer files copied by hand
      !(& "$AppRoot\installed-version.ps1") -and ($state.messages -join '|') -ceq "$($W.Updating -f '1.0.1')|suspend|exit"
    }
  }
  Test-Case 'old tray comes back when the new one does not start' {
    Use-TestApp {
      $files['src/tray.ps1'] = 'param([switch]$SelfTest,$AppRoot,$ReadyEvent) "PASS new"; if (!$SelfTest) { exit 3 }'
      Request-Update
      Step-Update
      $update.job.Process.WaitForExit()
      Step-Update
      !$update.phase -and !(& "$AppRoot\installed-version.ps1") -and
        ($state.messages -join '|') -ceq "$($W.Updating -f '1.0.1')|suspend|resume|$($W.UpdateBroken)"
    }
  }
  Test-Case 'update check runs once a day, can be off and stays silent without internet' {
    Use-TestApp {
      function Get-Date { [datetime]$state.now }
      function Start-UpdateJob($phase) { $state.checks++; $update.phase = $phase; $update.job = $job }
      $ReadyEvent = ''
      $job = @{Process=@{HasExited=$true; ExitCode=1}; Reply=[Threading.Tasks.Task]::FromResult([string]'offline')}
      $config = @{updates=@{check=$false}}
      $state.checks = 0
      $state.now = '2026-12-18T10:00:00'
      Show-Update @{}
      if ($state.checks) { return $false }
      $config.updates.check = $true
      foreach ($i in 1..3) { Show-Update @{}; Step-Update }
      $update.day = ''; $update.offer = $null # a restart
      Show-Update @{}; Step-Update
      if ($state.checks -ne 1 -or $update.offer -ne '1.0.1' -or $state.messages.Count) { return $false }
      $state.now = '2026-12-19T10:00:00'
      Show-Update @{}
      $state.checks -eq 2
    }
  }
  Test-Case 'headless status refresh leaves the error log empty' {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
    [void][IO.Directory]::CreateDirectory($dir)
    try {
      Copy-Item -Path "$PSScriptRoot\*" -Include *.ps1,version.txt,update-key.xml -Destination $dir
      Copy-Item -LiteralPath $configPath -Destination "$dir\config.local.json"
      [void][IO.Directory]::CreateDirectory("$dir\logs")
      Copy-Item -LiteralPath "$LogDir\status.json" -Destination "$dir\logs"
      # Require a completed refresh even if conhost exits successfully without running the script.
      @'
param($file)
$ErrorActionPreference = 'Stop'
# An interactive parent can leave conhost with a working buffer. Also replay
# the scheduled-task cmdlet failure seen when the logon task has no reader.
if ($file -eq 'replay.json') {
  function Get-ScheduledTask { throw 'EndProcessing: console output buffer unavailable (0xE9)' }
}
& "$PSScriptRoot\tray.ps1" -Demo -Check -LogDir "$PSScriptRoot\logs" |
  Set-Content -LiteralPath "$PSScriptRoot\$file" -Encoding UTF8
'@ | Set-Content -LiteralPath "$dir\refresh.ps1" -Encoding UTF8
      foreach ($file in 'snapshot.json','replay.json') {
        $argsLine = '--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "{0}\refresh.ps1" {1}' -f $dir,$file
        $child = Start-Process conhost.exe -ArgumentList $argsLine -WindowStyle Hidden -Wait -PassThru
        $logFile = "$dir\tray-error.log"
        if ([IO.File]::Exists($logFile) -and [IO.File]::ReadAllText($logFile).Length) {
          throw [IO.File]::ReadAllText($logFile)
        }
        if ($child.ExitCode) { throw "conhost exited with $($child.ExitCode)" }
        $snapshot = [IO.File]::ReadAllText("$dir\$file") | ConvertFrom-Json
        if ($snapshot.State -notin 'unfinished','starting') { throw "$file status was $($snapshot.State)" }
      }
      $true
    } finally { Remove-Item -LiteralPath $dir -Recurse -Force }
  }
}

if (!$SelfTest -and !$exporting) {
# Check reminder identities every refresh, even when the icon stays the same.
$script:notes = @{}
$script:firstSeen = $null
if (!$Demo -and (Test-Path -LiteralPath $NoteFile)) {
  foreach ($note in (Get-Content -LiteralPath $NoteFile -Encoding UTF8)) {
    $script:notes[$note]=$true
    if ($note -match '^first (.+)$') { $script:firstSeen = [datetime]$Matches[1] }
  }
}
if ($Check) { Get-Status | ConvertTo-Json -Depth 3; exit 0 }
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -Namespace BackupTray -Name Native -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr icon);'
[void][BackupTray.Native]::SetProcessDPIAware()
[System.Windows.Forms.Application]::EnableVisualStyles()

if (!$SelfTest -and !$exporting) {
$mutexName = 'Local\BackupTray'
if ($Demo) { $mutexName = 'Local\BackupTrayDemo' }
$script:mutex = New-Object System.Threading.Mutex($false, $mutexName)
if (-not $Check -and -not $script:mutex.WaitOne(0)) { exit 0 }   # -Check only reads, so it may run beside the icon
}
# Demo: every look in turn, 12 seconds each
$script:demoStart = Get-Date
function Get-DemoStatus($sec = ((Get-Date) - $script:demoStart).TotalSeconds) {
  $phase = [int][math]::Floor($sec / 12) % 5
  $update.offer = if ($phase -eq 4) { 'demo' }
  $yesterday = (Get-Date).Date.AddDays(-1).AddHours(19).AddMinutes(11)
  $s = @{ State = 'ok'; Step = ''; Percent = -1; DoneGB = ''; TotalGB = ''; Eta = ''; Files = @()
          Anchor = $yesterday; LastOk = $yesterday; LastEnd = $yesterday; LastFailed = $false; New = 1204; Changed = 87; Minutes = 12 }
  switch ($phase) {
    0 { $pct = [int](40 + ($sec % 12) * 4)
        $s.State = 'running'; $s.Step = $W.StepAll; $s.Percent = $pct
        $s.DoneGB = (6.1 * $pct / 100).ToString('0.0', [Globalization.CultureInfo]::InvariantCulture); $s.TotalGB = '6.1'
        $s.Eta = '0:{0:00}:{1:00}' -f [int](30 - $pct / 4), 10
        $s.Files = $demoFiles }
    1 { $s.UsedBytes = 225000000000; $s.UsageDate = $yesterday }
    2 { $s.Reason = Format-Failure @{result=@{device=5; wsl=3}}; $s.State = 'failed'; $s.LastFailed = $true; $s.LastEnd = (Get-Date).AddMinutes(-5) }
    3 { $s.State = 'old'; $s.LastOk = (Get-Date).AddDays(-4); $s.LastEnd = $s.LastOk }
  }
  return $s
}

function Initialize-Panel {
$preview = $SelfTest -or $exporting
# Theme: dark, like Windows 11's own flyouts
$colorBg = C 43 43 43; $colorCard = C 50 50 50; $colorLine = C 61 61 61; $colorTrack = C 69 69 69
$colorText = C 255 255 255; $colorSub = C 197 197 197; $colorAccent = C 96 205 255; $colorWarn = C 255 179 71
$colorOff = C 55 55 55; $colorOffText = C 138 138 138; $colorOnText = [System.Drawing.Color]::Black
if ($lightTheme) {   # like Windows 11's light flyouts
  $colorBg = C 249 249 249; $colorCard = C 255 255 255; $colorLine = C 229 229 229; $colorTrack = C 214 214 214
  $colorText = C 27 27 27; $colorSub = C 93 93 93; $colorAccent = C 0 95 184; $colorWarn = C 157 93 0
  $colorOff = C 229 229 229; $colorOffText = C 120 120 120; $colorOnText = [System.Drawing.Color]::White
}

function Px([double]$n) { [int][math]::Round($n * $k) }
$IW = Px 330      # inner width
$Big = @{ ok = (New-Box (Px 28) 'tick' 0 $colorText $colorAccent $colorWarn); warn = (New-Box (Px 28) 'warn' 0 $colorText $colorAccent $colorWarn); none = (New-Box (Px 28) 'none' 0 $colorText $colorAccent $colorWarn) }
$BigSpin = @(); for ($a = 0; $a -lt 360; $a += 45) { $BigSpin += (New-Box (Px 28) 'spin' $a $colorText $colorAccent $colorWarn) }

function F([single]$size, [string]$style = 'Regular', [string]$family = 'Segoe UI') {
  if ($preview) { $size = $size * $k / $screenScale }
  New-Object System.Drawing.Font($family, $size, [System.Drawing.FontStyle]$style)
}
function Pad([int]$l, [int]$t, [int]$r, [int]$b) { New-Object System.Windows.Forms.Padding((Px $l), (Px $t), (Px $r), (Px $b)) }
function New-Text([single]$size, $color, [string]$style = 'Regular') {
  $l = New-Object System.Windows.Forms.Label
  $l.UseMnemonic = $false
  $l.AutoSize = $true; $l.Font = F $size $style; $l.ForeColor = $color; $l.BackColor = [System.Drawing.Color]::Transparent
  $l.Margin = Pad 0 0 0 0
  return $l
}
function Enable-Buffering($control) {
  $property = [System.Windows.Forms.Control].GetProperty('DoubleBuffered',[System.Reflection.BindingFlags]'Instance,NonPublic')
  $property.SetValue($control,$true,$null)
}
function New-Stack {
  $p = New-Object System.Windows.Forms.TableLayoutPanel
  Enable-Buffering $p
  $p.ColumnCount = 1; $p.AutoSize = $true; $p.AutoSizeMode = 'GrowAndShrink'; $p.Margin = Pad 0 0 0 0; $p.Padding = Pad 0 0 0 0
  return $p
}

$form = New-Object System.Windows.Forms.Form
Enable-Buffering $form
$form.FormBorderStyle = 'None'
$form.ShowInTaskbar = $false
$form.TopMost = $true
$form.StartPosition = 'Manual'
$form.BackColor = $colorBg
$form.ForeColor = $colorText
$form.AutoSize = $true
$form.AutoSizeMode = 'GrowAndShrink'
$form.Font = F 10

$root = New-Stack
$root.Padding = Pad 20 20 20 16
if ($preview) {
  # A hidden form makes every child report Visible=false. Render its client
  # area independently so WinForms lays out the same visible rows.
  $root.Font = $form.Font
  $root.BackColor = $form.BackColor
  $root.ForeColor = $form.ForeColor
  $root.CreateControl()
} else { $form.Controls.Add($root) }

# Header: icon, title, subtitle
$head = New-Object System.Windows.Forms.TableLayoutPanel
Enable-Buffering $head
$head.ColumnCount = 2; $head.AutoSize = $true; $head.Margin = Pad 0 0 0 14
$pic = New-Object System.Windows.Forms.PictureBox
$pic.Size = New-Object System.Drawing.Size((Px 28), (Px 28)); $pic.Margin = Pad 0 2 12 0
$titles = New-Stack
$lTitle = New-Text 11.5 $colorText 'Bold'
$lSub = New-Text 9 $colorSub
$lSub.MaximumSize = New-Object System.Drawing.Size(($IW - (Px 40)), 0)
$titles.Controls.Add($lTitle); $titles.Controls.Add($lSub)
$head.Controls.Add($pic, 0, 0); $head.Controls.Add($titles, 1, 0)
$root.Controls.Add($head)

# Progress: a thin bar and one line under it
$prog = New-Stack; $prog.Margin = Pad 0 0 0 14
$track = New-Object System.Windows.Forms.Panel
$track.Size = New-Object System.Drawing.Size($IW, (Px 4)); $track.BackColor = $colorTrack; $track.Margin = Pad 0 0 0 8
$fill = New-Object System.Windows.Forms.Panel
$fill.BackColor = $colorAccent; $fill.Location = New-Object System.Drawing.Point(0, 0); $fill.Size = New-Object System.Drawing.Size(0, (Px 4))
$track.Controls.Add($fill)
$progLine = New-Object System.Windows.Forms.Panel
$progLine.Size = New-Object System.Drawing.Size($IW, (Px 18)); $progLine.Margin = Pad 0 0 0 0
$lAmount = New-Text 9 $colorSub; $lAmount.Dock = 'Left'
$lLeft = New-Text 9 $colorSub; $lLeft.Dock = 'Right'
$progLine.Controls.Add($lLeft); $progLine.Controls.Add($lAmount)
$prog.Controls.Add($track); $prog.Controls.Add($progLine)
$root.Controls.Add($prog)

# Files being sent, in a card
$filesCard = New-Stack; $filesCard.BackColor = $colorCard; $filesCard.Padding = Pad 12 10 12 10; $filesCard.Margin = Pad 0 0 0 14
$lSending = New-Text 9 $colorSub; $lSending.Text = $W.SendingNow; $lSending.Margin = Pad 0 0 0 4
$filesCard.Controls.Add($lSending)
$fileLabels = @()
for ($i = 0; $i -lt 4; $i++) {
  $l = New-Object System.Windows.Forms.Label
  $l.UseMnemonic = $false
  $l.AutoSize = $false; $l.AutoEllipsis = $true; $l.Size = New-Object System.Drawing.Size(($IW - (Px 24)), (Px 18))
  $l.Font = F 9 'Regular' 'Cascadia Mono'; $l.ForeColor = $colorText; $l.Margin = Pad 0 2 0 0
  $filesCard.Controls.Add($l); $fileLabels += $l
}
$root.Controls.Add($filesCard)

# After a backup: two tiles
$tiles = New-Object System.Windows.Forms.TableLayoutPanel
Enable-Buffering $tiles
$tiles.ColumnCount = 2; $tiles.AutoSize = $true; $tiles.Margin = Pad 0 0 0 12
function New-Tile([string]$label) {
  $t = New-Stack; $t.BackColor = $colorCard; $t.Padding = Pad 12 10 12 10; $t.Margin = Pad 0 0 8 0
  $t.MinimumSize = New-Object System.Drawing.Size((($IW - (Px 8)) / 2), 0)
  $n = New-Text 15 $colorText 'Bold'; $d = New-Text 9 $colorSub; $d.Text = $label
  $t.Controls.Add($n); $t.Controls.Add($d)
  return @{ Panel = $t; Number = $n }
}
$tNew = New-Tile $W.NewFiles; $tChanged = New-Tile $W.ChangedFiles
$tChanged.Panel.Margin = Pad 0 0 0 0
$tiles.Controls.Add($tNew.Panel, 0, 0); $tiles.Controls.Add($tChanged.Panel, 1, 0)
$root.Controls.Add($tiles)
$lNext = New-Text 9 $colorSub; $lNext.Margin = Pad 0 0 0 14
$lNext.MaximumSize = New-Object System.Drawing.Size($IW, 0)
$root.Controls.Add($lNext)
$lUsage = New-Text 9 $colorSub
$lUsage.MaximumSize = New-Object System.Drawing.Size($IW, 0)
$lUsage.Margin = Pad 0 0 0 14
$root.Controls.Add($lUsage)

# Line, then last backup and the button
$sep = New-Object System.Windows.Forms.Panel
$sep.Size = New-Object System.Drawing.Size($IW, 1); $sep.BackColor = $colorLine; $sep.Margin = Pad 0 0 0 12
$root.Controls.Add($sep)
$foot = New-Object System.Windows.Forms.Panel
$foot.Size = New-Object System.Drawing.Size($IW, (Px 36)); $foot.Margin = Pad 0 0 0 0
$lLast = New-Text 9 $colorSub
$btn = New-Object System.Windows.Forms.Button
$btn.Text = $W.Now; $btn.FlatStyle = 'Flat'; $btn.FlatAppearance.BorderSize = 0
$btn.Font = F 9.5 'Bold'; $btn.Size = New-Object System.Drawing.Size((Px 140), (Px 36)); $btn.Cursor = 'Hand'
$btn.Left = $IW - $btn.Width
$btn.TabIndex = 0
$btnUpdate = New-Object System.Windows.Forms.Button
$btnUpdate.FlatStyle = 'Flat'; $btnUpdate.FlatAppearance.BorderColor = $colorAccent
$btnUpdate.ForeColor = $colorAccent; $btnUpdate.BackColor = $colorBg
$btnUpdate.Font = F 9.5; $btnUpdate.Cursor = 'Hand'; $btnUpdate.TabIndex = 1
$btnUpdate.Height = $btn.Height; $btnUpdate.Visible = $false
$updateClick = {
  try {
    if (!$Demo) {
      Request-Update
      Update-Tray $script:status
      if ($form.Visible) { Update-Form $script:status }
    }
  } catch { Write-Err "Update: $_" }
}
$btnUpdate.Add_Click($updateClick)
# Windows draws the text of a disabled flat button in a fixed dark grey, unreadable on a dark background.
$btnUpdate.Add_Paint({ param($button,$e)
  if ($button.Enabled) { return }
  $area = [Drawing.Rectangle]::Inflate($button.ClientRectangle, -2, -2)
  $brush = New-Object Drawing.SolidBrush($button.BackColor)
  $e.Graphics.FillRectangle($brush, $area); $brush.Dispose()
  [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $button.Text, $button.Font, $area, $colorSub, 'HorizontalCenter, VerticalCenter, SingleLine')
})
$lLast.AutoSize = $false; $lLast.TextAlign = 'MiddleLeft'; $lLast.Size = New-Object System.Drawing.Size(($IW - (Px 130)), (Px 36))
$foot.Controls.Add($lLast); $foot.Controls.Add($btn); $foot.Controls.Add($btnUpdate)
$root.Controls.Add($foot)

$script:requestPending = $false
$script:status = $null
$script:bigFrame = 0

function Format-Next($t) {
  $now = Get-Date; $hm = $t.ToString('HH:mm')
  if ($t.Date -eq $now.Date) { return ($W.Today -f $hm) }
  if ($t.Date -eq $now.Date.AddDays(1)) { return ($W.Tomorrow -f $hm) }
  return $t.ToString('d MMM') + $W.At + $hm
}
function Set-ControlValue($control,$property,$value) {
  if ($control.$property -cne $value) { $control.$property = $value }
}
function Set-Button([bool]$on) {
  Set-ControlValue $btn 'Enabled' ($on)
  if ($on) { Set-ControlValue $btn 'BackColor' ($colorAccent); Set-ControlValue $btn 'ForeColor' ($colorOnText) }
  else { Set-ControlValue $btn 'BackColor' ($colorOff); Set-ControlValue $btn 'ForeColor' ($colorOffText) }
}

function Set-Footer {
  $space = if ($btn.Visible) { $IW - (Px 150) } else { $IW }
  $height = $btn.Height
  Set-ControlValue $lLast AutoEllipsis ([bool]$update.offer)
  Set-ControlValue $btnUpdate Visible ([bool]$update.offer)
  if ($update.offer) {
    $installing = $update.phase -in 'prepare','start'
    Set-ControlValue $btnUpdate Enabled (!$update.phase)
    Set-ControlValue $btnUpdate Text $(if ($installing) { $W.UpdatingShort } else { $W.UpdateShort })
    Set-ControlValue $btnUpdate AccessibleName ($(if ($installing) { $W.Updating } else { $W.UpdateNow }) -f $update.offer)
    $width = [Windows.Forms.TextRenderer]::MeasureText($btnUpdate.Text, $btnUpdate.Font).Width + (Px 20)
    $remaining = $space - $width - (Px 10)
    if ($remaining -lt [Windows.Forms.TextRenderer]::MeasureText($lLast.Text, $lLast.Font).Width) {
      $top = $btn.Height + (Px 8)
      $height = $top + $btn.Height
      $left = $IW - $width
    } else {
      $top = 0
      $left = $space - $width
      $space = $remaining
    }
    $btnUpdate.SetBounds($left, $top, $width, $btn.Height)
  }
  Set-ControlValue $lLast Width $space
  Set-ControlValue $foot Height $height
}

function Update-Form($s) {
  $form.SuspendLayout()
  $root.SuspendLayout()
  try {
    $starting = $s.State -eq 'starting'
    $isRun = $s.State -eq 'running'
    $isOk = $s.State -eq 'ok'
    switch ($s.State) {
      'cleanup' { Set-ControlValue $lTitle Text $W.Cleanup; Set-ControlValue $lSub Text '' }
      'starting' { Set-ControlValue $lTitle 'Text' ($W.Starting); Set-ControlValue $lSub 'Text' $(if ($s.Unfinished) { $W.Unfinished } else { $W.StartingSub }) }
      'stopped' { Set-ControlValue $lTitle 'Text' ($W.Stopped); Set-ControlValue $lSub 'Text' ($W.StopSub) }
      'unavailable' { Set-ControlValue $lTitle 'Text' ($W.Unavailable); Set-ControlValue $lSub 'Text' ('') }
      'running' { Set-ControlValue $lTitle 'Text' ($W.Running); Set-ControlValue $lSub 'Text' ($s.Step) }
      'ok'      { Set-ControlValue $lTitle 'Text' ($W.Done); $subtitle = Format-When $s.LastEnd; if ($null -ne $s.Minutes) { $subtitle += $Dot + ($W.Took -f $s.Minutes) }; Set-ControlValue $lSub 'Text' ($subtitle) }
      'failed'  { Set-ControlValue $lTitle 'Text' ($W.FailTitle); Set-ControlValue $lSub 'Text' ($s.Reason) }
      'old'     { $title = if ($s.LastOk) { $W.OldTitle -f (Get-Days $s) } else { $W.LastNone }; Set-ControlValue $lTitle 'Text' ($title); Set-ControlValue $lSub 'Text' ($W.OldSub) }
      'full'    { Set-ControlValue $lTitle 'Text' ($W.FullTitle); Set-ControlValue $lSub 'Text' (($W.FullSub -f $s.FullPct) + $Dot + ($W.UsageDate -f $s.UsageDate.ToString('d MMM yyyy'))) }
      'unfinished' { Set-ControlValue $lTitle 'Text' ($W.Unfinished); Set-ControlValue $lSub 'Text' ($W.FailSub) }
      'check' { Set-ControlValue $lTitle 'Text' ($W.CheckAttention); Set-ControlValue $lSub 'Text' ($W.FullHelp) }
      default   { Set-ControlValue $lTitle 'Text' ($W.Unknown); Set-ControlValue $lSub 'Text' ($W.LastNone) }
    }
    if ($s.Skipped) {
      $detail = $lSub.Text + $Dot + ($W.Skipped -f $s.Skipped)
      if ($s.SkipAttention) {
        if ($isOk) { Set-ControlValue $lTitle Text $W.Attention }
        $detail += $Dot + $W.BusyWeek
      }
      Set-ControlValue $lSub Text $detail
    }
    if ($s.Stopping) { Set-ControlValue $lTitle Text $W.Stopping; Set-ControlValue $lSub Text $W.WaitStop }
    Set-ControlValue $lUsage Text (Format-Usage $s)
    if (-not $isRun) {
      if ($s.SkipAttention) { Set-ControlValue $pic Image $Big.warn } elseif ($isOk) { Set-ControlValue $pic 'Image' ($Big.ok) } elseif ($s.State -eq 'failed' -or $s.State -eq 'old' -or $s.State -eq 'full' -or $s.State -eq 'unfinished' -or $s.State -eq 'check') { Set-ControlValue $pic 'Image' ($Big.warn) } else { Set-ControlValue $pic 'Image' ($Big.none) }
    }

    Set-ControlValue $prog 'Visible' ($isRun -and ($s.Percent -ge 0 -or $s.InRestic))
    Set-ControlValue $track 'Visible' ($s.Percent -ge 0)
    if ($isRun) {
      if ($s.Percent -ge 0) {
        Set-ControlValue $fill 'Width' ([int]($IW * [math]::Min(100, $s.Percent) / 100))
        Set-ControlValue $lAmount 'Text' (($W.Progress -f $s.DoneGB, $s.TotalGB, $s.Percent))
        if ($s.Eta) { Set-ControlValue $lLeft 'Text' (($W.Left -f (Format-Eta $s.Eta))) } else { Set-ControlValue $lLeft 'Text' ('') }
      } else { Set-ControlValue $fill 'Width' (0); Set-ControlValue $lAmount 'Text' ($W.Scanning); Set-ControlValue $lLeft 'Text' ('') }
    }
    Set-ControlValue $filesCard 'Visible' ($isRun -and $s.Files.Count -gt 0)
    for ($i = 0; $i -lt $fileLabels.Count; $i++) {
      if ($i -lt $s.Files.Count) {
        $f = $s.Files[$i] -replace '^/home/[^/]+/', '~/' -replace '^/C/Users/[^/]+/', '~\'
        Set-ControlValue $fileLabels[$i] 'Text' ($f); Set-ControlValue $fileLabels[$i] 'Visible' ($true)
      } else { Set-ControlValue $fileLabels[$i] 'Visible' ($false) }
    }
    Set-ControlValue $tiles 'Visible' ($isOk -and $s.New -ne $null)
    if ($tiles.Visible) { Set-ControlValue $tNew.Number 'Text' ($s.New.ToString('N0')); Set-ControlValue $tChanged.Number 'Text' ($s.Changed.ToString('N0')) }
    Set-ControlValue $lNext 'Visible' ($s.VersionHint -or (!$isRun -and !$starting -and $s.State -notin 'unavailable','cleanup'))
    if ($s.VersionHint) { Set-ControlValue $lNext 'Text' ($W.Versions) }
    elseif ($lNext.Visible) { Set-ControlValue $lNext 'Text' ($W.Next -f (Format-Next (Next-Backup $s))) }
    if (!$isOk -and $s.State -notin 'stopped','cleanup') {
      if ($s.LastOk) { Set-ControlValue $lLast 'Text' ($W.Last -f (Format-When $s.LastOk)) } else { Set-ControlValue $lLast 'Text' ($W.LastNone) }
    } else { Set-ControlValue $lLast 'Text' ('') }
    $canStart = !$isRun -and !$s.Busy -and !$starting
    if ($isRun) { Set-ControlValue $btn 'Text' ($W.Stop) } elseif ($s.State -in 'failed','unfinished') { Set-ControlValue $btn Text $W.Retry } else { Set-ControlValue $btn 'Text' ($W.Now) }
    Set-Button (($canStart -or ($isRun -and !$s.Stopping -and !$s.Publishing)) -and !$script:requestPending)
    Set-ControlValue $btn 'Visible' ($canStart -or ($isRun -and !$s.Stopping -and !$s.Publishing))
    Set-Footer
  } finally {
    $root.ResumeLayout($true)
    $form.ResumeLayout($true)
  }
  if ($form.Visible) { Place-Form }
}

} # Initialize-Panel

# Exercise the same controls and demo data without a tray or message loop.
function Invoke-PanelPreviews($folder) {
  $Demo = $true
  $intervalHours = 1
  $quota = 1000000000000
  $update = @{offer=$null; phase=''}
  $gg = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
  try { $screenScale = $gg.DpiX / 96.0 } finally { $gg.Dispose() }
  $samples = [ordered]@{ok=12; 'ok-update'=12; 'running-update'=6; 'failed-update'=24; updating=12}
  foreach ($language in 'en','nl') {
    $dutch = $language -eq 'nl'
    $W = Get-Words
    foreach ($theme in 'light','dark') {
      $lightTheme = $theme -eq 'light'
      foreach ($percent in 100,150) {
        $k = $percent / 100.0
        . Initialize-Panel
        try {
          foreach ($sample in $samples.Keys) {
            $name = "$language-$theme-$percent-$sample"
            $s = Get-DemoStatus $samples[$sample]
            $update.offer = if ($sample -ne 'ok') { '1.2.0' }
            $update.phase = if ($sample -eq 'updating') { 'prepare' } else { '' }
            Update-Form $s
            if ($s.State -eq 'running') { $pic.Image = $BigSpin[0] }
            $root.Size = $root.GetPreferredSize([Drawing.Size]::Empty)
            $root.PerformLayout()
            if ($SelfTest) {
              if ($btnUpdate.Visible -ne ($sample -ne 'ok') -or !$btn.Visible) { throw "$name visibility" }
              if ($btnUpdate.Visible) {
                if ($btnUpdate.Enabled -ne ($sample -ne 'updating')) { throw "$name enabled" }
                if (!$btnUpdate.TabStop -or $btnUpdate.AccessibleName -notlike '*1.2.0*') { throw "$name accessibility" }
              }
              foreach ($control in $foot.Controls) {
                if (!$control.Visible) { continue }
                if (!$foot.ClientRectangle.Contains($control.Bounds)) { throw "$name outside footer" }
                foreach ($other in $foot.Controls) {
                  if ($other.Visible -and $other -ne $control -and $control.Bounds.IntersectsWith($other.Bounds)) {
                    throw "$name overlapping footer controls"
                  }
                }
              }
              if ($sample -eq 'updating') {
                $update.phase = 'start'
                Set-Footer
                if (!$btnUpdate.Visible -or $btnUpdate.Enabled -or $btnUpdate.Text -ne $W.UpdatingShort) { throw "$name starting" }
                $update.offer = $null
                Set-Footer
                if ($btnUpdate.Visible -or $foot.Height -ne $btn.Height) { throw "$name offer removed" }
              }
              if ($sample -eq 'ok-update') {
                $script:updateClicks = 0
                $Demo = $false
                try { $btnUpdate.PerformClick() } finally { $Demo = $true }
                if ($script:updateClicks -ne 1) { throw "$name update click count $script:updateClicks" }
              }
            } else {
              $bitmap = New-Object Drawing.Bitmap($root.Width, $root.Height)
              try {
                $root.DrawToBitmap($bitmap, $root.ClientRectangle)
                $bitmap.Save("$($folder.FullName)\$name.png", [Drawing.Imaging.ImageFormat]::Png)
              } finally { $bitmap.Dispose() }
            }
          }
        } finally {
          $root.Dispose()
          $form.Dispose()
          foreach ($image in $Big.Values) { $image.Dispose() }
          foreach ($image in $BigSpin) { $image.Dispose() }
        }
      }
    }
  }
}

if ($SelfTest) {
  function Request-Update { $script:updateClicks++ }
  function Update-Tray {}
  Test-Case 'update button, click and footer layout in every panel preview' {
    Invoke-PanelPreviews
    $true
  }
  if ($script:failures) { exit 1 }
  exit 0
}
if ($exporting) {
  $folder = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ExportPanel))
  Invoke-PanelPreviews $folder
  exit 0
}

$lightTheme = $false
try { $lightTheme = (Get-ItemPropertyValue $themePath SystemUsesLightTheme) -eq 1 } catch { Write-Err "Display: $_" }
$Icons = @{}
$size = [Math]::Max(16, [System.Windows.Forms.SystemInformation]::SmallIconSize.Width)
foreach ($name in $trayFrames.Keys) {
  $bmp = New-TrayBitmap $size $name $lightTheme
  try {
    $handle = $bmp.GetHicon()
    try { $Icons[$name] = [Drawing.Icon]::FromHandle($handle).Clone() }
    finally { [void][BackupTray.Native]::DestroyIcon($handle) }
  } finally { $bmp.Dispose() }
}

# The window that opens on a click
$k = 1.0
try { $gg = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $k = $gg.DpiX / 96.0; $gg.Dispose() } catch { Write-Err "Display: $_" }
Add-Type -Namespace BackupTray -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);'

. Initialize-Panel

function Place-Form {
  $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  $location = New-Object System.Drawing.Point(($wa.Right - $form.Width - (Px 12)), ($wa.Bottom - $form.Height - (Px 12)))
  Set-ControlValue $form Location $location
}

function Show-Form {
  if (((Get-Date) - $script:hiddenAt).TotalMilliseconds -lt 400) { return }   # the click that just closed it
  $form.Opacity = 0
  $form.Show()
  Update-Form $script:status
  try { $v = 2; [void][BackupTray.Dwm]::DwmSetWindowAttribute($form.Handle, 33, [ref]$v, 4)
        $c = 0x003D3D3D; [void][BackupTray.Dwm]::DwmSetWindowAttribute($form.Handle, 34, [ref]$c, 4) } catch { Write-Err "Display: $_" }
  $form.PerformLayout()
  Place-Form
  $form.Opacity = 1
  $form.Activate()
}

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = $Icons.none
$tray.Text = $W.Unknown
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miUpdate = $menu.Items.Add('')
$miUpdate.Visible = $false
$miNow = $menu.Items.Add($W.Now)
$miQuit = $menu.Items.Add($W.Quit)
$tray.ContextMenuStrip = $menu
$tray.Visible = $true

function Update-Tray($s) {
  Set-ControlValue $miNow Enabled (!$s.Busy -and $s.State -ne 'running')
  Set-ControlValue $miUpdate Text ($(if ($update.phase -in 'prepare','start') { $W.Updating } else { $W.UpdateNow }) -f $update.offer)
  Set-ControlValue $miUpdate Enabled (!$Demo -and !$update.phase)
  $miUpdate.Visible = !$Demo -and [bool]$update.offer
  switch ($s.State) {
    'cleanup' { $t = $W.Cleanup }
    'starting' { $t = $W.Starting }
    'unavailable' { $t = $W.Unavailable }
    'running' { if ($s.Percent -ge 0) { $t = ($W.Running + ': ' + $s.Percent + '%'); if ($s.Eta) { $t += ', ' + ($W.Left -f (Format-Eta $s.Eta)) } } else { $t = $W.Running } }
    'ok'      { $t = $W.Last -f (Format-When $s.LastEnd) }
    'failed'  { $t = $W.FailTitle }
    'old'     { $t = if ($s.LastOk) { $W.OldTitle -f (Get-Days $s) } else { $W.LastNone } }
    'full'    { $t = $W.FullTitle }
    'stopped' { $t = $W.Stopped + $Dot + ($W.Next -f (Format-Next (Next-Backup $s))) }
    'unfinished' { $t = $W.Unfinished }
    'check' { $t = $W.CheckAttention }
    default   { $t = $W.LastNone }
  }
  if ($s.Skipped -and $s.State -eq 'ok') {
    $t = if ($s.SkipAttention) { $W.Attention } else { $W.Done }
    $t += $Dot + ($W.Skipped -f $s.Skipped)
  }
  if ($s.Stopping) { $t = $W.Stopping }
  Set-ControlValue $tray Text (Format-TrayTip $t)
  Set-ControlValue $tray Icon $Icons[(Get-TrayFrame $s $script:frame)]
}
function Complete-Request {
  $script:requestPending = $false
  if (!$Demo) { $script:status = Get-Status }
  Update-Tray $script:status
  if ($form.Visible) { Update-Form $script:status }
}
function Show-RequestMessage([string]$message,[string]$title=$W.Attention) {
  [void][System.Windows.Forms.MessageBox]::Show($message, $title, 'OK', 'Information')
}
function Stop-Backup {
  if ($Demo -or $script:requestPending) { return }
  $script:requestPending = $true
  $btn.Enabled = $false; $miNow.Enabled = $false
  Set-ControlValue $lTitle Text $W.Stopping
  Set-ControlValue $lSub Text $W.WaitStop
  $form.Update()
  try {
    $record = Read-Text $statusPath | ConvertFrom-Json
    if ($record.state -ne 'running' -or $record.run_id -ne $script:status.Id -or
        $record.phase -in 'publish','finishing' -or !(Test-RunOwner $record)) { throw 'Run changed' }
    $active = @(Get-RunningBackupTasks)
    if ($active.Count -ne 1) { throw 'Cannot identify a single active backup task' }
    Save-Text "$base\$stopName" $record.started
  } catch { Write-Err "Stop backup: $_"; Show-RequestMessage $W.StopUnconfirmed }
  finally { Complete-Request }
}

function Start-Backup {
  if ($Demo -or $script:requestPending) { return }
  $script:requestPending = $true
  $btn.Enabled = $false; $miNow.Enabled = $false; $form.Refresh()
  try {
    $before = Read-Text $statusPath | ConvertFrom-Json
    if (Get-BackupTaskRunning) { return }
    Start-ScheduledTask -TaskPath '\' -TaskName $NowTask -ErrorAction Stop
    for ($i=0; $i -lt 40; $i++) {
      Start-Sleep -Milliseconds 200
      $current = Read-Text $statusPath | ConvertFrom-Json
      if ($current.run_id -and $current.run_id -ne $before.run_id) { return }
    }
    throw 'No new run was recorded'
  } catch { Write-Err "Start backup: $_"; Show-RequestMessage $W.RequestFailed }
  finally { Complete-Request }
}

$btn.Add_Click({ if ($script:status.State -eq 'running') { Stop-Backup } else { Start-Backup } })
$miNow.Add_Click({ Start-Backup })
$miUpdate.Add_Click($updateClick)
function Exit-Tray { $tray.Visible = $false; $tray.Dispose(); [System.Windows.Forms.Application]::Exit() }
function Suspend-Tray { $form.Hide(); $tray.Visible = $false; $script:mutex.ReleaseMutex() }
function Resume-Tray {
  try { [void]$script:mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] {} # The new tray was stopped; this one owns it now.
  $tray.Visible = $true
}
function Show-Balloon($title,$message) { if ($tray.Visible) { $tray.ShowBalloonTip(10000,$title,$message,'Info') } }
$miQuit.Add_Click({ Exit-Tray })
$script:hiddenAt = [datetime]::MinValue
$form.Add_FormClosing({
  param($sender,$eventArgs)
  if ($eventArgs.CloseReason -eq 'UserClosing') { $eventArgs.Cancel=$true; $sender.Hide() }
})
$form.Add_Deactivate({ $form.Hide(); $script:hiddenAt = Get-Date })
$tray.Add_MouseClick({ param($sender, $e)
  if ($e.Button -eq 'Left') { if ($form.Visible) { $form.Hide() } else { Show-Form } } })
$tray.Add_BalloonTipClicked({ Show-Form })

# The app folder may be closed to this account. The icon works without its notes.
function Save-Note($line) {
  try { Add-Content -LiteralPath $NoteFile -Encoding UTF8 -Value $line } catch { Write-Err "Notes: $_" }
}
if (!$Demo -and !$script:firstSeen) {
  $script:firstSeen = Get-Date
  Save-Note "first $($script:firstSeen.ToString('o'))"
}
function Send-Reminder($id,$title,$message) {
  if ($Demo -or $script:notes.ContainsKey($id)) { return }
  Show-Balloon $title $message
  $script:notes[$id]=$true
  Save-Note $id
}
$script:tick = 0
$script:frame = 0
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 150
$timer.Add_Tick({
  try {
    if ($script:requestPending) { return }
    $wasReady = Test-UpdateReady
    Step-Update
    if ($wasReady -ne (Test-UpdateReady)) {
      Update-Tray $script:status
      if ($form.Visible) { Update-Form $script:status }
    }
    if ($update.phase -eq 'start') { return }
    $script:tick++
    if ($script:tick % 13 -eq 1 -or -not $script:status) {
      if ($Demo) { $script:status = Get-DemoStatus } else { $script:status = Get-Status }
      $s = $script:status
      Update-Tray $s
      Notify $s
      if (!$Demo) {
        $wasReady = Test-UpdateReady
        Show-Update $s
        if ($wasReady -ne (Test-UpdateReady)) { Update-Tray $s }
      }
      if ($form.Visible) { Update-Form $s }
    }
    if ($script:status.State -eq 'running') {
      $script:frame = ($script:frame + 1) % $BigSpin.Count
      $tray.Icon = $Icons[(Get-TrayFrame $script:status $script:frame)]
      if ($form.Visible) { $pic.Image = $BigSpin[$script:frame] }
    }
  } catch { Write-Err $_.Exception.Message }
})
$timer.Start()

try { [System.Windows.Forms.Application]::Run((New-Object System.Windows.Forms.ApplicationContext)) }
finally {
  foreach ($image in $Icons.Values) { $image.Dispose() }
  foreach ($image in $Big.Values) { $image.Dispose() }
  foreach ($image in $BigSpin) { $image.Dispose() }
}
