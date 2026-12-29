# Changelog

## v0.3.1

- Fix the menu's profile backup preview with the OneDrive default. It passed `%OneDrive%\Backup` as an explicit `-Destination`, which the backup script rejects because OneDrive lives inside the profile. The printed next step failed the same way.
- Check elevation before any cleanup when `Invoke-WslMaintenance -Apply -Compact` runs. An unelevated run used to clear caches and only then report "Administrator required". A `-WhatIf` preview still runs without elevation.
- Show `wsl.exe` and DiskPart output while a disk is compacted, including the DiskPart error text when it fails. Only the result object goes to the pipeline.
- Fail the restore drill and its report verification when hidden and read-only attributes, the 2001 timestamp or the empty folder are not restored.
- Keep Ubuntu cleanup running when `~/.cache` or `~/.vscode-server` is a symlink. The path is skipped with a warning, and `uv cache clean` does not run when the uv cache is a symlink or sits behind one. A missing `/var/cache/apt/archives` no longer stops `--system` before the summary, and a missing uv cache is no longer counted as an item.
- Delete the harness report after a passing drill from the menu instead of leaving one in `%TEMP%` on every run. A failed run keeps it.
- Check out `.cmd` files with CRLF line endings, so cmd.exe finds their labels.
- Upload the VSS drill report from CI. Make the menu preview test check the `deps` and `robocopy` entries, which it skipped.

## v0.3.0

- Pick a utility from an interactive menu that runs only previews, status views and self-tests. Check dependencies with `-CheckDependencies`.
- Report freed space in Ubuntu cleanup: size per path and an estimate in preview, measured removal and `df` usage before and after in apply mode.
- Estimate how much WSL compaction could return before and after cleanup, and report the reclaimed space afterward.
- Add a VSS backup and restore drill on a disposable profile with a locked file, a long path and non-ASCII names. It passed on Windows 11 with matching SHA-256 digests.
- Fix the administrator check that refused compaction for elevated members of the Administrators group.
- Detect PowerShell started from WSL through its parent processes. The previous check never fired because WSL does not pass `WSL_INTEROP` to Windows programs.
- Log profile backup errors when popups are disabled. Refuse VSS mode in PowerShell 7, where the snapshot could not be deleted.
- Run Pester in Windows PowerShell 5.1 and PowerShell 7, add bats suites for cleanup and Robocopy, and check them with ShellCheck.

## v0.2.0

- Preview selected cache sizes and running processes before optional WSL cleanup and compaction.
- Inspect disk and Windows Update state and preview copy jobs.
- Back up a selected directory with exclusions and verify a real 7-Zip restore in CI.
- Add screenshots, Pester tests and ShellCheck. Full VSS profile recovery and live compaction still need separate testing.

## v0.1.0

Windows and Ubuntu maintenance, backup examples and WSL disk compaction.
