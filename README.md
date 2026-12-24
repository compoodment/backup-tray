# Backup tray for Windows

Watch a backup from the notification area, see the files being sent, start an
extra run or request a stop between commands. The tray reads the backup's
status and progress log. Windows Task Scheduler runs the backup even when
the tray is closed. Choose English or Dutch independently of the backup type.

* **Snapshots** use restic to encrypt and back up Windows files. A second
  snapshot can cover a Linux directory in Windows Subsystem for Linux (WSL).
* **Copies and snapshots** use rclone to copy an online source and Windows
  profile folders to separate directories on a remote. Restic also takes an
  encrypted snapshot of the local folders. The online source is only copied.
  Ordinary rclone copies are readable at the destination unless you configure
  encryption on the remote. Replaced files go under `versions` by run date.
  Removing a source file leaves its destination copy in place. Plan space for
  versions and snapshots. This mode never prunes them automatically.

## Requirements and self-test

Use Windows PowerShell 5.1, Windows Task Scheduler and a Windows desktop
for the tray. You need restic for either mode, plus WinGet and rclone for
copies. WSL and its own restic installation are optional for snapshots.

Download or unpack the full project into a protected folder writable by
the backup account. Keep the examples and sample logs together with the
source tree. From the project root run

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -STA -File .\src\tray.ps1 -SelfTest
$LASTEXITCODE
```

Windows blocks scripts by default. `-ExecutionPolicy RemoteSigned` allows
them for this one command, so leave the policy of the whole machine alone.
Windows also marks downloaded files. Read the scripts first, then clear the
mark with `Get-ChildItem .\src -Filter *.ps1 | Unblock-File`.

Expect no FAIL lines and exit code 0. This checks examples, sample logs
and a tray refresh in a temporary directory. It skips your local settings
and does not run a backup or verify access to storage.

## Tests

On every push and pull request, [Windows backup tests](.github/workflows/test.yml)
runs the tray self-test and then real restic and rclone on a disposable Windows
runner. Each case uses made-up files in a fresh temporary folder. WebDAV listens
only on 127.0.0.1. The elevated launcher creates a temporary standard
user, stages read-only tools and registers two limited scheduled tasks for that
user. The suite runs in the new profile and temporarily redirects its Documents
folder. A failed run keeps the test log for seven days.

Use only a disposable Windows VM with the default profile location. From the
checkout root in elevated Windows PowerShell, set `RUNNER_TEMP` to an empty
local folder, run the workflow's verified download step, then run
`powershell.exe -NoProfile -File .\tests\run-standard.ps1 -IKnowThisIsATestPc`.
The launcher removes the tasks and account. Discard the VM afterwards to
remove the profile, staged files and any remaining test data.

When preparing a new release, pin the previous published zip and its SHA-256
in the workflow for the update and rollback test.

## Install

1. Copy either [snapshot.json](examples/snapshot.json) or
   [copy.json](examples/copy.json) to `src\config.local.json`. Edit the copy
   before running the app. Replace the example paths and remote names.
   Pick a destination outside your sources on separate storage. The sample
   BackupDrive path alone gives no protection against disk failure.
   Keep the private configuration, credentials and logs out of version control.
2. Create `dataDirectory` and close it to other accounts **before** you save
   the passphrase there. A new folder directly under `C:\` can be read and
   changed by every account on the PC. With your own path:

   ```powershell
   icacls "C:\BackupData" /inheritance:r /grant:r "${env:USERDOMAIN}\${env:USERNAME}:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F"
   icacls "C:\BackupData"
   ```

   The second command must list only your account, SYSTEM and Administrators.
   Run it as the account that makes the backups, and do the same for the
   project folder. For snapshots put `restic.exe` there. For copies install restic and rclone
   with WinGet under the account that will run the tasks. The app expects one
   executable for each under that account's WinGet Packages folder. Configure
   both remotes with `rclone config`. For SFTP configure noninteractive SSH
   access and verify the host key before scheduling a run.
3. For an existing repository with an empty password, set top-level
   `"noPassword": true`, leave `password.txt` absent and skip the
   `RESTIC_PASSWORD_FILE` assignment below. In a fresh shell add
   `--insecure-no-password` to each restic repository command, including
   restores and WSL commands. Anyone with repository access can read
   these backups. The app refuses this option if the file exists.

   Otherwise save the restic passphrase in `password.txt` in the data directory and
   store a recovery copy separately. The app uses the file by reference.
   Run the following in PowerShell from the project root. For a **new**
   repository only, run `& $restic init` after these assignments. For an
   existing repository, verify access with `& $restic snapshots`.

   ```powershell
   $cfg = Get-Content .\src\config.local.json -Encoding UTF8 -Raw | ConvertFrom-Json
   $data = [Environment]::ExpandEnvironmentVariables($cfg.dataDirectory)
   $env:RESTIC_REPOSITORY = [Environment]::ExpandEnvironmentVariables($cfg.repository)
   $env:RESTIC_PASSWORD_FILE = Join-Path $data 'password.txt'
   $restic = if ($cfg.copy) { 'restic.exe' } else { Join-Path $data 'restic.exe' }
   ```

4. In Task Scheduler create two tasks in the root folder under the same
   account. Use the two names in `schedule.tasks` in order. Both launch
   `powershell.exe` with
   `-NoProfile -ExecutionPolicy RemoteSigned -File "<full path to backup.ps1>"`.
   Trigger the first every hour on the hour. Give the second no trigger,
   allow on-demand starts and append `-Force` to its arguments. If you enable
   volume snapshots, both tasks need highest privileges. Read the warning at
   [volumeSnapshot](#snapshot-options) first. Protect the script and
   configuration directory from edits by other users.
5. Start `powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -STA -File .\src\tray.ps1`. For automatic
   startup create a logon task, running only when the user is logged on, that
   starts `conhost.exe` with `--headless powershell.exe -NoProfile
   -ExecutionPolicy RemoteSigned -STA -File "<full path to tray.ps1>"`.
   Without `conhost.exe --headless` a window stays open, and closing it stops
   the tray. Select **Back up now**, inspect the result in
   `dataDirectory\logs` and try a restore. Use `-Demo` to preview the tray or
   `-Check` to print status. Restart the tray after editing the config.

To preview the window without a configuration, run
`powershell.exe -NoProfile -STA -File .\src\tray.ps1 -ExportPanel FOLDER`.
It saves 40 PNGs in the folder you specify, covering both languages, light
and dark themes, and 100% and 150% display scales.

## Configuration

Use UTF-8 JSON. Double backslashes inside JSON strings. Windows paths and
the repository can use environment variables such as `%USERPROFILE%`.

| Field | Meaning |
| --- | --- |
| `language` | `en` or `nl` |
| `dataDirectory` | Absolute Windows directory for state, logs and the password file. Use a separate directory for each installation. |
| `repository`, `snapshotHost` | Restic destination and stable host label. Use a unique label per backup. Never put a user name with password in the destination: other programs can see it while a backup runs. |
| `sources` | Absolute file or folder paths for snapshots. In copy mode give folder names relative to the Windows profile. Redirected Documents, Desktop and Pictures are included too. |
| `boxBytes` | Positive decimal capacity in bytes or `"unknown"`. Use unknown for shared storage or a restricted account. |
| `schedule.dailyHours` | Local hours from 0 to 23. Later attempts skip after the day's first success. |
| `schedule.intervalHours` | Use instead of daily hours. Wait this many hours from the start of the last successful run. Failures retry at the next eligible trigger. |
| `updates` | `repository` is the GitHub `owner/name` that releases come from. Set `check` to false, or leave `updates` out, to switch update checks off. |
| `notifications` | `overdueDays` sets the age warning. `reminders` enables one overdue notification per day. `storagePercent` sets the tray warning for a known capacity. |

While a backup runs, Windows keeps the PC and display awake. The app
releases both requests on success, stop or failure. Power settings stay unchanged.

A restic snapshot with only locked files skipped counts as done, including
for scheduling and retention. The tray shows the count and warns when the
same file has been skipped for seven days. See `skipped` in
`logs\status.json` for the set, path and first skip time. A successful
run clears files it could read. Other read errors and unexplained restic
exit codes still fail the run. Rclone errors still fail their copy step.
While a file has been skipped for seven days or more, `weeklyRetention`
deletes nothing, because an old snapshot may hold its last copy.

Only a sharing violation skips a busy run. Other lock errors fail the task
and are recorded in `logs\lock-errors.log` when writable.

Usage comes from the latest successful run. Missing or stale measurements
show as unknown. For SFTP repositories at the account root the app counts
encrypted data files. Other snapshot destinations use restic raw data
statistics. Copy mode measures the dedicated destination remote using
`rclone size`, excluding `copy.ignoreUsage` patterns. These measurements
may differ from a provider's bill.

### Snapshot options

* For snapshots choose either `sources` or `includeFile`. Give the latter as
  a filename in the data directory. Each run reads one literal absolute
  Windows path per UTF-8 line, trims surrounding whitespace and skips blank
  lines and lines starting with `#`. Environment variables expand only in
  inline sources. Both forms also cover redirected Documents, Desktop and
  Pictures when their standard profile paths are listed. An unreadable or
  empty list fails the run.
* `volumeSnapshot` enables Windows Volume Shadow Copy, so files in use are
  backed up too. **It also means the backup runs with administrator rights**
  while restic, the scripts and the settings stay in folders you can change
  without them. Any program running under your account could replace one and
  get administrator rights without a prompt. Leave it false unless you accept
  that on this PC.
* `excludeFile` names a
  case-insensitive restic exclusion list in the data directory. Missing
  explicit sources fail the run.
* `weeklyRetention` enables **deletion** after successful backups. About
  weekly it removes matching snapshots older than 176 days, keeps daily
  snapshots within 14 days, weekly within two months and monthly within
  six months, then prunes. The newest five of each set always stay. Leave it
  false until you review this policy.
* `gameBackup` is an optional path to Ludusavi. Include its output folder in
  the sources. Errors are logged and the backup continues.
* `wsl` takes `distribution`, `user`, Linux `source`, Linux `restic` executable
  and `dataDirectory` as mounted in Linux. Provide `exclude-wsl.txt` there.
  Both systems must reach the same repository.
* For two SSH routes to the same repository, `probe` takes `host`, `port`,
  `alternatePort` and `alternateRepository`. Configure both aliases in SSH.

For a combined backup start with [snapshot-wsl.json](examples/snapshot-wsl.json).
Replace the placeholders and paths. Create `include.txt`, `exclude.txt` and
`exclude-wsl.txt` in the data directory. The exclusion lists can be empty.
Remove `gameBackup` if unused. Configure the SSH alias `backup-host` in
Windows and Linux. Remove `probe` for one route. For two routes set both
ports and configure `backup-alternate` too. Verify that both systems and
all routes list the same snapshots before scheduling.

### Copy options

Set `copy.source` to the online rclone path and `copy.remote` to a separate
destination remote ending in a colon. Use different top-level names for
`sourceFolder`, `deviceFolder` and the restic repository. Reserve `versions`
and `status` for the app. `exclude` contains rclone exclusion patterns for
the online source. Missing profile folders are logged and skipped. At least
one local folder must exist. Keep `-original` destinations for redirected
folders distinct from other source names. After the copies and snapshot succeed the app
uploads and checks a completion record in `status/last-run.txt`.

By default each job compares source hashes with its saved inventory.
The first run and files without hashes require a full transfer.

To take over a trusted existing copy, set these fields inside `copy`.
Replace the example time with the last successful run of the previous
script **minus one day**. The app uses that time as written.

```json
{
  "adoptExisting": true,
  "adoptedAt": "2026-12-20T13:00:00+01:00",
  "check": "sample"
}
```

Adoption defaults to off. Each job without inventory needs a readable,
nonempty destination listing. It copies missing files, different sizes and
anything modified after the cutoff, keeping replacements in `versions`.
Older files of equal path and size are trusted without comparing contents.
After interruption the app lists again and retries uncertain transfers.

Windows can move Documents, Desktop and Pictures, for example into OneDrive.
The app follows them. Set `copy.followMovedFolders` to `false` if the moved
folders are in the online source already: then it copies only the folders
in the profile itself.

Keep the state directory. With adoption enabled, files without a source
hash use source size and modification time on later runs. Equal-size
edits with unchanged dates can go undetected.

Set `copy.transfers` and `copy.checkers` to positive integers (defaults 2
and 4). Copies and checks use a five-minute timeout, three attempts and
ten low-level retries.

Once a week, starting with the first run, the app checks current online
files under the backup lock. With `copy.check` set to `"full"` (default) it
downloads and compares all of them. With `"sample"` it checks every source
path and size, then compares a random selection of whole files byte for
byte. `copy.checkSampleBytes` is a positive integer, default 5000000000
bytes per side. Larger files get only the size check. If none fit, only
paths and sizes are checked. See `kind` in `logs\check.json`.
If a reported file changed, appeared or disappeared after copying, the app
rechecks the remaining files and records the count of late files in
`logs\check.json` as `lateFiles`. The next backup picks up new and changed files.
Both checks ignore destination-only files. A failed check fails the run and retries
on the next attempt. Confirmed differences take priority over read errors.
See the run’s `.differences` and `.missing` files in `logs`.

## Updates

When you sign in, and at most once a day, the tray asks GitHub for the newest
release, without a login. GitHub sees the internet address of your PC when it
checks. When an update is ready, you get one message and an upward arrow
appears on the tray icon. Click the icon and choose **Update**, or right-click
it and choose **Update now**. Nothing is installed until you choose to update.
Without internet the tray tries again the next day.

After the click the app downloads the release and checks that it is newer and
signed with the key belonging to the installed version (`src/update-key.xml`,
updates stay off while that file is a placeholder). The new version must then
pass its own self-test and show a working icon before it counts. Otherwise the
old version stays and a message says why. This takes a minute or two.

Program files in use are never overwritten. Each update is placed complete in
`src\versions\<version>`, and only a finished one gets the file
`confirmed.txt`. The scripts in `src` start the newest confirmed version, so
your scheduled tasks stay as they are and a backup always runs on one whole
version. Settings, passwords, logs, tasks and the data directory are not
touched. The previous version is kept.

To go back, wait until no backup runs, close the icon, delete the newest
folder in `src\versions` and start the tray again. Newer files that you copy
into `src` by hand also take over by themselves.

**With `volumeSnapshot` on, the app does not update itself.** It then skips
the check, offers nothing and refuses to install, whatever `updates.check`
says. That setting runs the backup with administrator rights, while an app
that updates itself needs a folder your own account can change. Any program
running under your account could change the scripts there and get administrator
rights at the next backup. So let only administrators change the project
folder, including `src\versions`, and copy new versions into `src` as
administrator. The same risk applies to `restic.exe` and the settings, which
that backup also uses.

If the app folder is closed to you, the tray says so and never asks for
administrator rights.

### Make a release

For maintainers, on Linux with Python, git and openssl, in the public checkout.
Keep the private key outside the repository, with a backup: without it,
installed apps accept no further updates. Give it a passphrase. openssl asks
for that in the terminal, once per release.

1. Once: create an RSA key of at least 3072 bits and put the output of
   `tools/release.py --public-key <key.pem>` in `src/update-key.xml`.
2. Raise `src/version.txt`, describe the change at the top of `CHANGELOG.md`,
   run the self-test on Windows and commit.
3. Run `git fetch --tags`, then `tools/release.py <key.pem> <output folder>`.
   It stops if a release tag on GitHub is missing here, builds the zip and
   signature, checks them with the key of the last release and prints the
   `gh release create` command. Push, then run that.

An update never replaces the files directly in `src`, including the starter
scripts `installed-version.ps1` and the first lines of `backup.ps1` and
`tray.ps1`. To fix a fault in those, ask people to copy the new files into
`src` by hand.

### If the private key is stolen

1. Secure the GitHub account first: change the password, end other sessions
   and remove access tokens. The key alone does not reach installed apps, a
   thief also has to publish a release.
2. Create a new key and put its public half in `src/update-key.xml`. Publish
   the next version signed with the **old** key, adding `--new-key` to
   `tools/release.py`. Apps that install it accept only the new key from then
   on. Sign later releases with the new key.
3. Tell everyone who has not updated yet. Their app still trusts the stolen
   key, and refuses releases signed with the new one. They must copy the new
   version by hand.

Going back to an older version also brings back its key. After a theft, do not
go back to a version from before the new key.

## One-time migration

With rclone.exe on PATH, run this with your own paths:

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\src\migrate.ps1 -Source archive:files -Destination online:files
```

Keep the destination idle during migration. Restarts
skip existing files. A download check reports conflicts for manual review.

## Restore

Repeat the PowerShell assignments above. List snapshots and select an ID by
date, host and tags. Restore into an empty directory outside your sources.

```powershell
& $restic snapshots
& $restic ls <snapshot-id>
& $restic restore <snapshot-id> --target "<empty restore directory>"
```

Replace the angle-bracket placeholders before running. For WSL restore
inside Linux with the Linux restic executable, the same repository and the
mounted password file (or the empty-password option) to preserve permissions.
For ordinary copies use
`rclone copy "destination:online" "<empty restore directory>"` with your
configured remote and folder, or select a specific directory under
`versions` for a replaced file. Open restored files and verify them before
replacing originals.

## Known limits

Only scheduled tasks run unattended backups. A missed daily hour needs
another configured hour or a manual run. A stop request waits for the
current command to finish. A successful run can still have skipped game
saves or missing optional profile folders. Check logs and test restores
regularly. Logs can contain file names and the app never deletes them, so
protect the folder and remove old ones yourself.

## Uninstall

Disable the scheduled and manual tasks and any tray logon task you created.
Wait for the current run to finish, quit the tray from its menu, then
remove those tasks and the app folder. Preserve your private settings,
repository location, passphrase and remote access details separately
before removing local data. Keep the backup destination intact and verify
you can restore from it. Restic and rclone may be shared with other tools.

## Support and license

Provided as is, with no guaranteed support. If reporting a problem, include
the backup mode, tool versions and steps to reproduce it with sample data.
Keep private settings, credentials and raw logs out of reports.

Released under the [MIT license](LICENSE).
