# Disk state by UniqueId

Use elevated Windows PowerShell. Save work, close applications using the disk and verify the ID before removing `-WhatIf`.

```powershell
Get-Disk | Format-List Number,FriendlyName,UniqueId,IsBoot,IsSystem,IsOffline
.\toggle-hdd-by-uniqueid.ps1 -action disable -uniqueId 'REPLACE_ME' -WhatIf
.\toggle-hdd-by-uniqueid.ps1 -action enable -uniqueId 'REPLACE_ME' -WhatIf
```

Disable takes the disk offline. Enable brings it back online. The script requires exactly one match and refuses boot and system disks.

## Verification

Run `.\toggle-hdd-by-uniqueid.ps1 -List | Format-Table` to see disk state and capacity without printing serial numbers.

![Disk states and capacities](../../docs/images/disk.png)
