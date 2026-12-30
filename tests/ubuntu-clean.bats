#!/usr/bin/env bats
# Ubuntu cleanup in a temporary home. Every tool that could reach outside it is stubbed.

setup() {
    root=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
    clean="$root/wsl/ubuntu-clean/ubuntu-clean.sh"
    work=$(mktemp -d "${TMPDIR:-/tmp}/ubuntu-clean-bats.XXXXXXXX")
    export HOME="$work/home"
    unset XDG_CACHE_HOME UV_CACHE_DIR WSL_DISTRO_NAME
    mkdir -p "$HOME" "$work/bin"
    for tool in sudo snap apt-get journalctl; do
        printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\n' "$tool" "$work" > "$work/bin/$tool"
    done
    # uv reports a cache inside the temporary home and records clean requests.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nif [ "$1 $2" = "cache dir" ]; then echo "%s/.cache/uv"; else echo "uv $*" >> "%s/calls"; fi\n' \
        "$HOME" "$work" > "$work/bin/uv"
    chmod +x "$work/bin/"*
    export PATH="$work/bin:$PATH"
}

teardown() {
    rm -rf -- "$work"
}

# Allocated size as the script measures it.
bytes() {
    du -sx -B1 -- "$1" | cut -f1
}

make_caches() {
    mkdir -p "$HOME/.cache/pip/http" "$HOME/.npm/_cacache" "$HOME/.cache/uv" "$HOME/.cache/other"
    head -c 300000 /dev/zero > "$HOME/.cache/pip/http/wheel"
    head -c 40000 /dev/zero > "$HOME/.npm/_cacache/index"
    head -c 70000 /dev/zero > "$HOME/.cache/uv/archive"
    echo keep > "$HOME/.cache/other/keep"
}

@test 'prints usage' {
    run bash "$clean" --help
    [ "$status" -eq 0 ]
    [[ "$output" == Usage:* ]]
}

@test 'rejects unknown options' {
    run bash "$clean" --everything
    [ "$status" -eq 2 ]
}

@test 'refuses to combine preview and apply' {
    make_caches
    run bash "$clean" --dry-run --apply
    [ "$status" -eq 2 ]
    [[ "$output" == *'Choose either --dry-run or --apply.'* ]]
    [ -f "$HOME/.cache/pip/http/wheel" ]
}

@test 'preview estimates selected bytes and keeps files' {
    make_caches
    expected=$(( $(bytes "$HOME/.cache/pip") + $(bytes "$HOME/.npm/_cacache") + $(bytes "$HOME/.cache/uv") ))
    run bash "$clean" --dry-run --caches
    [ "$status" -eq 0 ]
    [[ "$output" == *"Would run: rm -rf -- $HOME/.cache/pip"* ]]
    [[ "$output" == *"Would run: rm -rf -- $HOME/.npm/_cacache"* ]]
    [[ "$output" == *'Would run: uv cache clean'* ]]
    [[ "$output" == *"Estimated reclaimable: $expected bytes"* ]]
    [[ "$output" =~ Filesystem\ /[^:]*:\ [0-9.]+\ [KMGTP]?i?B\ used\ now,\ about\ [0-9.]+\ [KMGTP]?i?B\ after\ cleanup ]]
    [[ "$output" == *'Preview complete. No files were removed.'* ]]
    [ -f "$HOME/.cache/pip/http/wheel" ]
    [ -f "$HOME/.npm/_cacache/index" ]
    [ ! -e "$work/calls" ]
}

@test 'preview is the default mode' {
    make_caches
    run bash "$clean"
    [ "$status" -eq 0 ]
    [[ "$output" == *'Space summary (preview)'* ]]
    [ -f "$HOME/.cache/pip/http/wheel" ]
}

@test 'apply removes caches and reports measured space' {
    make_caches
    expected=$(( $(bytes "$HOME/.cache/pip") + $(bytes "$HOME/.npm/_cacache") ))
    run bash "$clean" --apply --caches
    [ "$status" -eq 0 ]
    [ ! -e "$HOME/.cache/pip" ]
    [ ! -e "$HOME/.npm/_cacache" ]
    [ -f "$HOME/.cache/other/keep" ]
    grep -qx 'uv cache clean' "$work/calls"
    [[ "$output" == *'Space summary (applied)'* ]]
    [[ "$output" == *"Removed $HOME/.cache/pip ("* ]]
    [[ "$output" == *"Removed paths: $expected bytes"* ]]
    [[ "$output" =~ Filesystem\ /[^:]*:\ [0-9.]+\ [KMGTP]?i?B\ used\ before,\ [0-9.]+\ [KMGTP]?i?B\ used\ after\ \( ]]
    [[ "$output" != *'compacted from Windows'* ]]
}

@test 'apply mentions compaction when the home is on the distro disk' {
    make_caches
    # Report one device for the home and the root, as in a default WSL install.
    cat > "$work/bin/df" << 'EOF'
#!/bin/sh
case "$*" in
    '--output=source -- '*) printf 'Filesystem\n/dev/fixture-root\n' ;;
    *) exec /usr/bin/df "$@" ;;
esac
EOF
    chmod +x "$work/bin/df"
    WSL_DISTRO_NAME=Fixture run bash "$clean" --apply --caches
    [ "$status" -eq 0 ]
    [[ "$output" == *'compacted from Windows'* ]]
}

@test 'apply skips the compaction hint for other filesystems' {
    make_caches
    # The root stays on the distro disk while the home is a separate mount on an attached disk.
    # The mount point is faked too, so a home on / behaves the same as one on tmpfs.
    cat > "$work/bin/df" << 'EOF'
#!/bin/sh
case "$*" in
    '--output=target -- '*) printf 'Mounted on\n%s\n' "$FIXTURE_MOUNT" ;;
    '--output=source -- /') printf 'Filesystem\n/dev/fixture-root\n' ;;
    '--output=source -- '*) printf 'Filesystem\n/dev/fixture-data\n' ;;
    *) exec /usr/bin/df "$@" ;;
esac
EOF
    chmod +x "$work/bin/df"
    FIXTURE_MOUNT="$work" WSL_DISTRO_NAME=Fixture run bash "$clean" --apply --caches
    [ "$status" -eq 0 ]
    [[ "$output" == *'freed'* ]]
    [[ "$output" != *'compacted from Windows'* ]]
}

@test 'skips paths behind a symlinked parent and cleans the rest' {
    mkdir -p "$HOME/sentinel/pip" "$HOME/vscode/data/logs" "$HOME/.npm/_cacache"
    head -c 40000 /dev/zero > "$HOME/.npm/_cacache/index"
    ln -s sentinel "$HOME/.cache"
    ln -s vscode "$HOME/.vscode-server"
    run bash "$clean" --apply --caches
    [ "$status" -eq 0 ]
    [[ "$output" == *"Skipping $HOME/.cache/pip: a parent directory is a symlink"* ]]
    [[ "$output" == *"Skipping $HOME/.vscode-server/data/logs: a parent directory is a symlink"* ]]
    [ -d "$HOME/sentinel/pip" ]
    [ -d "$HOME/vscode/data/logs" ]
    [ ! -e "$HOME/.npm/_cacache" ]
    [[ "$output" == *'Space summary (applied)'* ]]
}

@test 'never cleans a uv cache behind a symlink' {
    mkdir -p "$HOME/sentinel/uv"
    head -c 70000 /dev/zero > "$HOME/sentinel/uv/archive"
    ln -s sentinel "$HOME/.cache"
    for mode in --dry-run --apply; do
        run bash "$clean" "$mode" --caches
        [ "$status" -eq 0 ]
        [[ "$output" == *"Skipping the uv cache $HOME/.cache/uv: it or a parent directory is a symlink."* ]]
        [[ "$output" != *'uv cache clean'* ]]
        [ ! -e "$work/calls" ]
        [ -f "$HOME/sentinel/uv/archive" ]
    done
    # The cache directory itself is a symlink.
    rm "$HOME/.cache"
    mkdir "$HOME/.cache"
    ln -s ../sentinel/uv "$HOME/.cache/uv"
    run bash "$clean" --apply --caches
    [ "$status" -eq 0 ]
    [[ "$output" == *"Skipping the uv cache $HOME/.cache/uv"* ]]
    [ ! -e "$work/calls" ]
    [ -f "$HOME/sentinel/uv/archive" ]
}

@test 'cleans the uv cache when the home directory itself is a symlink' {
    mv "$HOME" "$work/home.real"
    ln -s home.real "$HOME"
    make_caches
    run bash "$clean" --dry-run --caches
    [ "$status" -eq 0 ]
    [[ "$output" == *'Would run: uv cache clean'* ]]
    [[ "$output" != *'Skipping the uv cache'* ]]
}

@test 'does not count an empty uv cache' {
    mkdir -p "$HOME/.cache/pip"
    head -c 30000 /dev/zero > "$HOME/.cache/pip/wheel"
    run bash "$clean" --dry-run --caches
    [ "$status" -eq 0 ]
    [[ "$output" =~ caches\ +[0-9.]+\ [KMGTP]?i?B\ selected\ in\ 1\ item ]]
    [[ "$output" != *'uv cache clean'* ]]
}

@test 'tools keep the active Claude version' {
    versions="$HOME/.local/share/claude/versions"
    mkdir -p "$versions" "$HOME/.local/bin"
    head -c 5000 /dev/zero > "$versions/1.0.0"
    head -c 9000 /dev/zero > "$versions/2.0.0"
    run bash "$clean" --apply --tools
    [ "$status" -eq 0 ]
    [ -f "$versions/1.0.0" ]
    ln -s ../share/claude/versions/2.0.0 "$HOME/.local/bin/claude"
    expected=$(bytes "$versions/1.0.0")
    run bash "$clean" --apply --tools
    [ "$status" -eq 0 ]
    [ -f "$versions/2.0.0" ]
    [ ! -e "$versions/1.0.0" ]
    [[ "$output" == *"Removed paths: $expected bytes"* ]]
    [[ "$output" == *'selected in 1 item(s)'* ]]
}

@test 'tools keep the active ChatGPT extension' {
    command -v jq >/dev/null || skip 'jq is not installed'
    extensions="$HOME/.vscode-server/extensions"
    mkdir -p "$extensions/openai.chatgpt-1.0" "$extensions/openai.chatgpt-2.0"
    printf '[{"identifier":{"id":"openai.chatgpt"},"relativeLocation":"openai.chatgpt-2.0"}]' > "$extensions/extensions.json"
    run bash "$clean" --apply --tools
    [ "$status" -eq 0 ]
    [ ! -e "$extensions/openai.chatgpt-1.0" ]
    [ -d "$extensions/openai.chatgpt-2.0" ]
}

@test 'system preview prints package jobs without running them' {
    run bash "$clean" --dry-run --system
    [ "$status" -eq 0 ]
    [[ "$output" == *'Would run: sudo apt-get clean'* ]]
    [[ "$output" == *'Would run: sudo apt-get autoremove --purge  # not estimated'* ]]
    [[ "$output" == *'Would run: sudo journalctl --vacuum-size=100M'* ]]
    [[ "$output" == *'Package removal is not estimated.'* ]]
    [[ "$output" =~ system\ +[0-9.]+\ [KMGTP]?i?B\ selected ]]
    run grep -qs '^sudo ' "$work/calls"
    [ "$status" -ne 0 ]
}

@test 'system apply calls the package tools' {
    run bash "$clean" --apply --system
    [ "$status" -eq 0 ]
    grep -qx 'sudo apt-get clean' "$work/calls"
    grep -qx 'sudo apt-get autoremove --purge' "$work/calls"
    grep -qx 'sudo journalctl --vacuum-size=100M' "$work/calls"
}

@test 'system preview survives a missing apt archive folder' {
    # find fails as it does when /var/cache/apt/archives does not exist.
    printf '#!/bin/sh\necho "find: No such file or directory" >&2\nexit 1\n' > "$work/bin/find"
    chmod +x "$work/bin/find"
    run bash "$clean" --dry-run --system
    [ "$status" -eq 0 ]
    [[ "$output" == *'Would run: sudo apt-get clean  # package archives 0 B'* ]]
    [[ "$output" == *'Preview complete. No files were removed.'* ]]
}
