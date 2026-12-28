# Preview a cloud sync

Configure an rclone remote separately. Use a dedicated destination directory. Review the transfer list before adding `-Apply`.

```powershell
.\Preview-Sync.ps1 -Source D:\Documents -Remote 'OneDrive:Backups/Documents'
.\Preview-Sync.ps1 -Source D:\Photos -Remote 'Dropbox:Backups/Photos'
```

The default passes `--dry-run`. With `-Apply`, sync can delete destination-only files after confirmation. Keep independent versioned backups. Log files and selected Drive sync folders are excluded.

## Verification

Use `-WhatIf` to review the destination and exclusions offline. The regular dry run contacts the remote.

![An offline rclone plan](../../docs/images/sync.png)
