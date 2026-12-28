#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
temp=$(mktemp -d /tmp/toolkit-tests.XXXXXXXX)
trap 'rm -rf -- "$temp"' EXIT
cp "$root/backup/robocopy-runner/run_robocopy.sh" "$temp/"
cd "$temp"
printf '#!/bin/sh\nexit "$MOCK_STATUS"\n' > powershell.exe
chmod +x powershell.exe
export PATH="$temp:$PATH"
printf 'robocopy.exe "A" "B" /L\r\nrobocopy.exe "C" "D" /L\r\n' > job.cmd
MOCK_STATUS=39 bash run_robocopy.sh job.cmd
for status in 1 40 48; do
    if MOCK_STATUS=$status bash run_robocopy.sh job.cmd; then exit 1; fi
done
mkdir -p .cache/pip
HOME="$temp" bash "$root/wsl/ubuntu-clean/ubuntu-clean.sh" --dry-run --caches | grep 'Would run: rm'
test -d .cache/pip
echo 'Shell checks passed'
