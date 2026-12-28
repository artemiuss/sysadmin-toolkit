# Windows Update restart policy

Run `.\Disable-WindowsUpdateAutoRestart.cmd` from a writable directory. The launcher requests elevation. The script saves three original registry values, enables scheduled installation and requests that automatic restarts be restricted while a user is signed in.

Keep `WindowsUpdate-RestartPolicy.backup.json` alongside the scripts. Run `.\Disable-WindowsUpdateAutoRestart.cmd -Restore` on the same computer to restore the original values. The backup is retained.

Pending restarts, administrator deadlines and organization policy can still apply. Save your work before installing updates.

## Verification

Run `.\Disable-WindowsUpdateAutoRestart.ps1 -Status` to compare existing and proposed values without elevation.

![Current and proposed registry policy values](../../docs/images/update.png)
