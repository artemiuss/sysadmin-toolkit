# Windows profile backup

Create a file-level archive of the current Windows profile from a Volume Shadow Copy (VSS). The script tests the archive with 7-Zip, verifies the destination copy using SHA-256 and then rotates older archives. By default it keeps three ZIP files under `OneDrive\Backup`.

## Run

Use elevated Windows PowerShell 5.1 as the profile owner. VSS mode refuses PowerShell 7, where the snapshot could not be deleted afterward. Install 7-Zip under Program Files. Allow room for both a temporary archive and a destination copy. Choose a dedicated backup folder outside the profile.

```powershell
.\simple-profile-backup.ps1 -Destination 'E:\Backups\Profile' -WhatIf
.\simple-profile-backup.ps1 -Destination 'E:\Backups\Profile' -Keep 5
.\simple-profile-backup.ps1 -Destination 'E:\Backups\Profile' -Encrypt
```

Omit `-Destination` to use an existing OneDrive folder. The script checks the local copy. Confirm cloud upload separately.

**Privacy** — a profile can contain credentials and personal documents. Default ZIP files are unencrypted. For an interactive encrypted 7z archive, use `-Encrypt`. Enter the password in 7-Zip and again for verification. Keep it in a separate secure location. Avoid this interactive mode in a scheduled task.

## What gets saved

The script excludes the OneDrive folder, selected temporary folders and lock files. A warning from 7-Zip stops rotation. ZIP and 7z archives each have their own retention count. Use a folder dedicated to this profile because matching `Profile_yyyy-MM-dd_HH-mm-ss` files are eligible for deletion.

A log beside the script records progress and errors. A mutex prevents concurrent runs in the same user session. The next run checks the VSS marker left by an interruption. Check for abandoned temporary files after a forced shutdown.

## Restore a file

1. Download the archive locally if using cloud storage. Open it in 7-Zip and run **Test**.
2. Extract into a new empty directory. Open several documents and compare them to known originals.
3. Close affected applications before copying the selected files back. Keep the existing files until you have verified the restored versions.

This is a file backup. Windows permissions, application state and a bootable system image require separate recovery planning. See [TODO](TODO.md).

## Verification

Run `.\Test-ProfileRestore.ps1` to create a disposable folder, compress it with 7-Zip, verify rotation and exclusions, extract a Unicode filename and compare SHA-256 digests. It removes its fixture directory afterward. This checks file recovery independently of VSS.

For a directory backup without a snapshot, specify `-SourceDirectory` and a separate `-Destination`. Keep files stable while the archive is created. Use a dedicated output folder for every source to keep rotation separate. A custom `-Exclude '*.tmp','*.cache'` applies to both modes. Use `-NoPopup` for unattended runs. Errors still go to the log.

![Disposable Windows archive restore test](../../docs/images/profile.png)

## Restore drill

`Test-VssRestoreDrill.ps1` checks the whole VSS path without touching your profile. It builds a disposable profile folder in `%TEMP%` with these items.

- Cyrillic, Greek and CJK names, brackets, `&` and `$` in a file name.
- A path longer than 260 characters and an empty folder.
- Hidden and read-only attributes and a timestamp from 2001.
- A mailbox file held open without sharing, plus files that the backup must exclude.

A direct backup must fail on the locked file. The unchanged profile mode then archives the folder from a snapshot. The drill extracts the archive into an empty folder and compares every file by path, size and SHA-256. It lists shadow copies before and after and deletes only the snapshot it created. After the control backup and before the snapshot, it stops when the volume's shadow storage has a size limit and less than 1 GiB of it is free, because a new snapshot could purge restore points. The check is skipped when the volume has no shadow storage entry yet, the limit is unbounded or the lookup fails. The report records what it found under `ShadowStorage`.

Run the drill in elevated Windows PowerShell 5.1. Verify the report afterward in a normal window.

```powershell
.\Test-VssRestoreDrill.ps1 -ReportPath $env:TEMP\vss-drill.json
.\Test-VssRestoreDrill.ps1 -VerifyReport $env:TEMP\vss-drill.json
```

`-SkipVss` checks the harness without elevation. Its report never verifies as a VSS drill. The menu runs only this mode and deletes the report when the harness passes. Without `-ReportPath`, a direct run writes `vss-drill-report-<time>.json` to the `-Scratch` folder, `%TEMP%` by default.

On 2026-12-29 the drill passed on Windows 11 build 26200 with 7-Zip 26.06. The direct backup failed on the locked file as expected. From the snapshot, all 10 files were restored with matching digests, including the locked mailbox and the deep path. Exclusions held, timestamps and attributes survived, the snapshot was deleted and the 10 existing shadow copies were unchanged. The archive SHA-256 was `95D851CBBBA5FD3BA2EBE4995C6FBA3BFB93873F50C3C33EF8C392FA65F71669`.

![Verification of the VSS drill report](../../docs/images/drill.png)
