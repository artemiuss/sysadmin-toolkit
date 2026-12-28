# Sysadmin toolkit

[![Checks](https://github.com/artemiuss/sysadmin-toolkit/actions/workflows/checks.yml/badge.svg)](https://github.com/artemiuss/sysadmin-toolkit/actions/workflows/checks.yml) · [Latest release](https://github.com/artemiuss/sysadmin-toolkit/releases/latest)

Small tools for Windows, WSL2 and backups. Each directory contains a standalone utility and its own usage notes. Start with the preview commands, especially when working with storage.

| Task | Tool | First step |
| --- | --- | --- |
| Free space inside Ubuntu | [Ubuntu cleanup](wsl/ubuntu-clean/) | `bash ubuntu-clean.sh --dry-run --all` |
| Reclaim space on the Windows host | [Compact a WSL disk](wsl/compact-vhdx/) | `.\Compact-WslDisk.ps1 -WhatIf` |
| Archive a Windows profile using VSS | [Profile backup](backup/windows-profile-backup/) | `.\simple-profile-backup.ps1 -Destination E:\Backups\Profile -WhatIf` |
| Run a trusted Windows copy job from WSL | [Robocopy runner](backup/robocopy-runner/) | Review the `/L` example |
| Preview an rclone sync | [Cloud sync](backup/rclone-examples/) | Omit `-Apply` |
| Configure Windows Update restart policy | [Restart policy](windows/disable-update-auto-restart/) | Read the rollback steps |
| Allow DLNA from a subnet | [Firewall rules](windows/dlna-firewall/) | `.\Apply-DLNA-Subnet.ps1 -WhatIf` |
| Take a specific disk online or offline | [Disk state](windows/toggle-disk/) | Identify the disk and use `-WhatIf` |

## Reclaim WSL space

First review caches inside Ubuntu. Apply only the desired categories. Close your Linux workloads and save all work. Then use the compaction tool from a separate Windows PowerShell window. It shuts down **all** WSL distributions before touching the selected virtual disk.

![Dry run of Ubuntu cache cleanup in a temporary home directory](docs/images/cleanup.png)

If Docker layers and agent worktrees keep growing the disk, [WSL physical disk automount](https://github.com/artemiuss/wsl-physical-disk-automount) can keep those paths on a separate ext4 drive. That reduces the need to interrupt agents for offline compaction.

## Checks

From the repository root run `.\tests\check.ps1` in Windows PowerShell 5.1 for parsing and mock disk tests. Run `bash tests/check.sh` as an ordinary Ubuntu user for cleanup tests in a temporary home and simulated Robocopy exit codes.

[Profile backup roadmap](backup/windows-profile-backup/TODO.md) · [MIT license](LICENSE)
