# Compact a WSL2 virtual disk

Use Windows PowerShell outside WSL. Back up the distribution first. Close Docker Desktop and anything that can restart WSL. Compaction stops **every** WSL distribution. Run the actual operation elevated.

```powershell
wsl.exe --list --verbose
.\Compact-WslDisk.ps1 -Distro Ubuntu -WhatIf
.\Compact-WslDisk.ps1 -Distro Ubuntu -Method DiskPart
.\Compact-WslDisk.ps1 -Distro Ubuntu -Method OptimizeVhd
```

Choose one method. OptimizeVhd requires the Hyper-V PowerShell module. Both methods look for `ext4.vhdx` in the selected distribution's registered base directory and ask for confirmation. The two legacy scripts forward to the corresponding method. Check the native output. The result lists the sizes before and after and the reclaimed space, which varies.

Start PowerShell from Windows, not from a WSL shell. The script looks for `wsl.exe` among its parent processes and refuses to compact, because stopping WSL would end that session. `-WhatIf` and `-Status` still work there.

## Verification

Use `.\Compact-WslDisk.ps1 -Status` for the current file length in bytes and GiB. This leaves running sessions alone.

![Current Ubuntu disk size in Windows](../../docs/images/compact.png)
