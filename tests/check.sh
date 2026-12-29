#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
temp=$(mktemp -d "${TMPDIR:-/tmp}/toolkit-tests.XXXXXXXX")
trap 'rm -rf -- "$temp"' EXIT
cp "$root/backup/robocopy-runner/run_robocopy.sh" "$temp/"
cd "$temp"
# shellcheck disable=SC2016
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
clean="$root/wsl/ubuntu-clean/ubuntu-clean.sh"
# Keep user caches and tooling isolated even if the runner has uv installed.
printf '#!/bin/sh\nexit 0\n' > uv
chmod +x uv
touch .cache/pip/fixture keep
if HOME="$temp" bash "$clean" --dry-run --apply; then exit 1; fi
test -f .cache/pip/fixture
HOME="$temp" bash "$clean" --apply --caches
test ! -d .cache/pip
test -f keep

mkdir -p sentinel/pip
rmdir .cache
ln -s sentinel .cache
# A symlinked parent is skipped with a warning; the run still finishes.
HOME="$temp" bash "$clean" --apply --caches 2>&1 | grep 'a parent directory is a symlink'
test -d sentinel/pip

mkdir -p .local/share/claude/versions .local/bin
touch .local/share/claude/versions/{current,old}
HOME="$temp" bash "$clean" --apply --tools
test -f .local/share/claude/versions/old
ln -s ../share/claude/versions/current .local/bin/claude
HOME="$temp" bash "$clean" --apply --tools
test -f .local/share/claude/versions/current
test ! -e .local/share/claude/versions/old
echo 'Shell checks passed'
