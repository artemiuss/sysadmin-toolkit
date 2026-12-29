# Sysadmin toolkit

[![Checks](https://github.com/artemiuss/sysadmin-toolkit/actions/workflows/checks.yml/badge.svg)](https://github.com/artemiuss/sysadmin-toolkit/actions/workflows/checks.yml) · [![Release](https://img.shields.io/github/v/release/artemiuss/sysadmin-toolkit)](https://github.com/artemiuss/sysadmin-toolkit/releases/latest) [![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

Small tools for Windows, WSL2 and backups. Each directory contains a standalone utility and its own usage notes. Start with the preview commands, especially when working with storage.

| Task | Tool | First step |
| --- | --- | --- |
| Pick a tool and check prerequisites | [Menu](Start-Toolkit.ps1) | `.\Start-Toolkit.ps1` |
| Free space inside Ubuntu | [Ubuntu cleanup](wsl/ubuntu-clean/) | `bash ubuntu-clean.sh --dry-run --all` |
| Reclaim space on the Windows host | [Compact a WSL disk](wsl/compact-vhdx/) | `.\Compact-WslDisk.ps1 -WhatIf` |
| Archive a Windows profile using VSS | [Profile backup](backup/windows-profile-backup/) | `.\simple-profile-backup.ps1 -Destination E:\Backups\Profile -WhatIf` |
| Prove that a VSS backup restores | [Restore drill](backup/windows-profile-backup/#restore-drill) | `.\Test-VssRestoreDrill.ps1` in elevated Windows PowerShell 5.1 |
| Run a trusted Windows copy job from WSL | [Robocopy runner](backup/robocopy-runner/) | Review the `/L` example |
| Preview an rclone sync | [Cloud sync](backup/rclone-examples/) | Omit `-Apply` |
| Configure Windows Update restart policy | [Restart policy](windows/disable-update-auto-restart/) | Read the rollback steps |
| Allow DLNA from a subnet | [Firewall rules](windows/dlna-firewall/) | `.\Apply-DLNA-Subnet.ps1 -WhatIf` |
| Take a specific disk online or offline | [Disk state](windows/toggle-disk/) | Identify the disk and use `-WhatIf` |

## Menu

Open the project folder in Windows PowerShell 5.1 and start the menu, or double-click `Start-Toolkit.cmd`.

```powershell
.\Start-Toolkit.ps1
.\Start-Toolkit.ps1 -CheckDependencies
.\Start-Toolkit.ps1 -List
.\Start-Toolkit.ps1 -Tool wsl-disk -Distro Ubuntu
```

The menu runs only previews, status views and self-tests on disposable files. After each preview it prints the command that makes the change, so you run it yourself after review. Scripts copied into one flat folder work too.

![Toolkit menu in Windows PowerShell](docs/images/menu.png)

The dependency check covers the PowerShell edition, elevation, 7-Zip, WSL and the distro disk, a session started from WSL, the VSS service, DiskPart, Robocopy, the disk and firewall cmdlets, Optimize-VHD, rclone, OneDrive and free temp space. Each row names the tools that need it.

![Dependency check started from WSL without elevation](docs/images/deps.png)

## Reclaim WSL space

First review caches inside Ubuntu. The preview shows the size of every selected path and the expected disk usage afterward. Apply only the desired categories. Apply mode measures each path before removal and compares filesystem usage before and after. Close your Linux workloads and save all work. Then use the compaction tool from a separate Windows PowerShell window. It shuts down **all** WSL distributions before touching the selected virtual disk.

![Cleanup preview in a disposable home directory](docs/images/cleanup.png)

If Docker layers and agent worktrees keep growing the disk, [WSL physical disk automount](https://github.com/artemiuss/wsl-physical-disk-automount) can keep those paths on a separate ext4 drive. That reduces the need to interrupt agents for offline compaction.

### One maintenance command

Run from a Windows copy of the project, outside the WSL session. Start with a preview.

```powershell
.\wsl\Invoke-WslMaintenance.ps1 -Distro Ubuntu
.\wsl\Invoke-WslMaintenance.ps1 -Distro Ubuntu -Apply
.\wsl\Invoke-WslMaintenance.ps1 -Distro Ubuntu -Apply -Compact
```

Choose one command per run. The first reports selected cache bytes, running distributions and the target distro's processes. It also compares the size of `ext4.vhdx` with the space in use inside the distro, which bounds what compaction could return. The second asks before clearing user caches and repeats that comparison. The third also requests a separate confirmation before stopping **all** WSL distros and compacting the specified disk, then reports the space returned to Windows. Use elevated Windows PowerShell for compaction. Without elevation, `-Compact` stops before any cleanup. DiskPart output appears while the disk is compacted. Review other distros and save all work first. The preview can start the selected distro.

Compaction refuses to run in PowerShell started from a WSL shell, because stopping WSL would end that session.

## Backup recovery drill

[`Test-VssRestoreDrill.ps1`](backup/windows-profile-backup/#restore-drill) backs up a disposable profile folder through VSS while one of its files is locked. It then restores the archive into an empty folder and compares every file by SHA-256. On 2026-12-29 it passed on Windows 11 with 7-Zip 26.06. All 10 files matched, the snapshot was deleted and existing shadow copies were unchanged.

## Checks

| Command | Covers |
| --- | --- |
| `.\tests\check.ps1` | Parsing, mock disk changes and compaction previews in Windows PowerShell 5.1 |
| `.\tests\pester.ps1` | Menu, dependency check, WSL guards, backup logging and the drill harness. Needs Pester 5.7 or a later 5.x, `[5.7,6.0)` |
| `bash tests/check.sh` | Cleanup in a temporary home and simulated Robocopy exit codes |
| `bats tests/` | Cleanup estimates and measured space with stubbed package tools, and the Robocopy runner |

Run Linux checks as an ordinary Ubuntu user. CI runs Pester in Windows PowerShell 5.1 and PowerShell 7, the bats suites, ShellCheck and a [7-Zip recovery exercise](backup/windows-profile-backup/) with disposable files. A separate CI job runs the VSS drill on the hosted runner. It does not gate releases.

[Profile backup roadmap](backup/windows-profile-backup/TODO.md) · [MIT license](LICENSE)

[Changelog](CHANGELOG.md) · [Roadmap](ROADMAP.md)
