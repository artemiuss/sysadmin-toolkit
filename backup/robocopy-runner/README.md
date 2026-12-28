# Robocopy runner

From WSL run `bash run_robocopy.sh example.cmd`. The example uses `/L` to list operations. Edit a copy with your own Windows paths. Keep one command per line and use double quotes around paths. Blank lines and lines beginning with `#` are skipped.

**Only run trusted job files.** Lines execute as PowerShell code. The prefix check does not sandbox commands. Review any mirroring or deletion options before use.

The wrapper keeps a lock and log per job name, accepts native Robocopy codes 0–7 and fails on 8 or higher. An optional executable `SendEmail.sh` beside the script receives a subject, message and log path on failure. No mail configuration is bundled.

## Verification

Run `bash run_robocopy.sh --preview example.cmd` to display the job without starting PowerShell or Robocopy.

![A read-only job preview](../../docs/images/copy.png)
