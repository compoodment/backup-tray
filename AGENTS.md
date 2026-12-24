# Contributing to Backup tray

Read README.md first. The backup-app contributors maintain this Windows backup tool.
Keep personal settings, credentials and real backup logs out of commits.
Use synthetic examples and keep both English and Dutch messages up to date.
From the repository root in Windows PowerShell 5.1, run
`powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -STA -File .\src\tray.ps1 -SelfTest`.
Expect exit code 0 and no FAIL lines. Use disposable data for restore tests.
Release only when the Windows backup tests workflow (.github/workflows/test.yml) is green for exactly that commit.
