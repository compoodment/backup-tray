# Changelog

## 1.2.0

* Show an upward arrow on the tray icon and a note in its tooltip while an
  update is ready, even during a backup or alongside a warning.
* Offer an **Update** button in the backup window as well as **Update now**
  in the tray menu.
* Keep showing the right status while the backup is replacing its status file.

## 1.1.1

* Retry weekly checks without files that changed, appeared or disappeared
  after copying. Other differences and read errors still fail the run.

## 1.1.0

* Take over an existing copy using source dates and destination sizes.
* Choose a weekly sample or a full comparison and limit concurrent transfers and checks.
* Leave folders that Windows moved into the online source out of the device copy.
* Support existing restic repositories with an empty password.
* Keep the computer and display awake while backing up.
* Show skipped locked files and warn after seven days. Other read errors still fail the backup.

## 1.0.0

First numbered version. The tray can now update the app: it tells you when a
new version is ready and installs it after one click on **Update now**.
