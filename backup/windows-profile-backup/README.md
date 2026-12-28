# Windows profile backup

Create a file-level archive of the current Windows profile from a Volume Shadow Copy (VSS). The script tests the archive with 7-Zip, verifies the destination copy using SHA-256 and then rotates older archives. By default it keeps three ZIP files under `OneDrive\Backup`.

## Run

Use elevated Windows PowerShell 5.1 as the profile owner. Install 7-Zip under Program Files. Allow room for both a temporary archive and a destination copy. Choose a dedicated backup folder outside the profile.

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

For a directory backup without a snapshot, specify `-SourceDirectory` and a separate `-Destination`. Keep files stable while the archive is created. Use a dedicated output folder for every source to keep rotation separate. A custom `-Exclude '*.tmp','*.cache'` applies to both modes. Use `-NoPopup` for unattended error handling.

![Disposable Windows archive restore test](../../docs/images/profile.png)
