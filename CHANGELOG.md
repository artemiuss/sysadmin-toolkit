# Changelog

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
