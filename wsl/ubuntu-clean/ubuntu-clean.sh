#!/usr/bin/env bash
set -euo pipefail
usage() {
    echo 'Usage: ubuntu-clean.sh [--dry-run|--apply] [--caches] [--tools] [--system] [--all]'
}
apply=false caches=false tools=false system=false
for option in "$@"; do
    case "$option" in
        --dry-run) apply=false ;;
        --apply) apply=true ;;
        --caches) caches=true ;;
        --tools) tools=true ;;
        --system) system=true ;;
        --all) caches=true tools=true system=true ;;
        --help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
if ! $caches && ! $tools && ! $system; then caches=true; fi
if (( EUID == 0 )); then echo 'Run as a regular user.' >&2; exit 1; fi
home=$(realpath -e "$HOME")
[[ -d "$home" && "$home" != / ]] || exit 1

run() {
    if $apply; then "$@"; else printf 'Would run: '; printf '%q ' "$@"; printf '\n'; fi
}
remove_path() {
    local path=$1
    if [[ -e "$path" || -L "$path" ]]; then
        [[ "$(realpath -e "$(dirname "$path")")/" == "$home/"* ]] || return 1
        run rm -rf -- "$path"
    fi
}
df -hT /
if $caches; then
    for item in .cache/Homebrew/{downloads,api,bootsnap} .cache/pip .npm/{_cacache,_npx} \
        .vscode-server/{data/CachedExtensionVSIXs,data/logs}; do
        remove_path "$home/$item"
    done
    if command -v uv >/dev/null; then run uv cache clean; fi
fi
if $tools; then
    versions="$home/.local/share/claude/versions"
    current=$(realpath -e "$home/.local/bin/claude" 2>/dev/null || true)
    if [[ -f "$current" && "$current" == "$versions/"* ]]; then
        for version in "$versions"/*; do
            if [[ -f "$version" && ! "$version" -ef "$current" ]]; then remove_path "$version"; fi
        done
    fi
    extensions="$home/.vscode-server/extensions"
    if [[ -f "$extensions/extensions.json" ]] && command -v jq >/dev/null; then
        active=$(jq -er '[.[] | select(.identifier.id == "openai.chatgpt") | .relativeLocation] |
            unique | if length == 1 then .[0] else empty end' "$extensions/extensions.json" || true)
        if [[ "$active" == openai.chatgpt-* && "$active" != */* && -d "$extensions/$active" ]]; then
            for version in "$extensions"/openai.chatgpt-*; do
                if [[ -d "$version" && ! "$version" -ef "$extensions/$active" ]]; then remove_path "$version"; fi
            done
        fi
    fi
fi
if $system; then
    run sudo apt-get clean
    run sudo apt-get autoremove --purge
    if command -v snap >/dev/null; then
        while read -r name revision; do
            run sudo snap remove "$name" --revision="$revision"
        done < <(LC_ALL=C snap list --all 2>/dev/null | awk 'NR>1 && $NF=="disabled" {print $1,$3}')
    fi
    run sudo journalctl --vacuum-size=100M
fi
if $apply; then df -hT /; fi
