#!/usr/bin/env bash
# Run a trusted list of one robocopy.exe invocation per line under WSL.
set -euo pipefail
if [[ $# == 2 && "$1" == --preview ]]; then
    [[ -f "$2" ]] || exit 2
    echo 'Job preview only. No commands executed.'
    cat -- "$2"
    exit 0
fi
if [[ $# != 1 || ! -f "$1" ]]; then echo 'Usage: run_robocopy.sh JOB.cmd' >&2; exit 2; fi
dir=$(cd -- "$(dirname -- "$0")" && pwd)
job=$(basename -- "$1" .cmd)
exec 9>"$dir/$job.lock"
flock -n 9 || { echo 'Job already running' >&2; exit 1; }
log="$dir/$job.log"
exec > >(tee "$log") 2>&1
trap 'rc=$?; if ((rc != 0)) && [[ -x "$dir/SendEmail.sh" ]]; then "$dir/SendEmail.sh" "$job" "Robocopy failed ($rc)" "$log" || true; fi' EXIT
count=0
while IFS= read -r line || [[ -n "$line" ]]; do
    line=${line%$'\r'}
    [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
    [[ "$line" =~ ^[[:space:]]*robocopy(\.exe)?[[:space:]] ]] || { echo 'Invalid job line' >&2; exit 2; }
    printf 'Running %s\n' "$line"
    # Preserve literal dollar signs inside double-quoted Windows paths.
    line=${line//\$/\`$}
    rc=0
    powershell.exe -NoProfile -NonInteractive -Command "\$ErrorActionPreference='Stop'; try { $line; exit (32 + \$LASTEXITCODE) } catch { Write-Error \$_ -ErrorAction Continue; exit 16 }" </dev/null || rc=$?
    # Native exit codes have a 32 offset so PowerShell parser errors stay distinct.
    if ((rc < 32)); then echo "PowerShell failed ($rc)"; exit 1; fi
    rc=$((rc - 32))
    if ((rc >= 8)); then echo "Robocopy failed ($rc)"; exit "$rc"; fi
    echo "Robocopy completed ($rc)"
    ((count+=1))
done < "$1"
if ((count == 0)); then echo 'Empty job' >&2; exit 2; fi
