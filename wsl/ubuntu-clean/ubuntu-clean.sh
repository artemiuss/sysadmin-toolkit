#!/usr/bin/env bash
set -euo pipefail
usage() {
    echo 'Usage: ubuntu-clean.sh [--dry-run|--apply] [--caches] [--tools] [--system] [--all]'
}
mode=preview
apply=false caches=false tools=false system=false
for option in "$@"; do
    case "$option" in
        --dry-run|--apply)
            if [[ "$mode" != preview && "$mode" != "$option" ]]; then
                echo 'Choose either --dry-run or --apply.' >&2
                exit 2
            fi
            mode=$option
            if [[ "$mode" == --apply ]]; then apply=true; fi
            ;;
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

# Print a byte count in binary units, for example 1.5 GiB.
human() {
    awk -v b="$1" 'BEGIN { split("B KiB MiB GiB TiB PiB", u); i = 1
        while (b >= 1024 && i < 6) { b /= 1024; i++ }
        if (i == 1) printf "%d %s", b, u[i]; else printf "%.1f %s", b, u[i] }'
}
mount_of() { df --output=target -- "$1" | awk 'NR == 2 { print $1 }'; }
used_on() { df -B1 --output=used -- "$1" | awk 'NR == 2 { print $1 }'; }
# Allocated bytes; unreadable entries make this an estimate.
size_of() { du -sx -B1 -- "$1" 2>/dev/null | cut -f1 || true; }

# User paths live on the home filesystem; package and journal jobs on the root filesystem.
home_fs=$(mount_of "$home")
root_fs=$home_fs
if $system; then root_fs=$(mount_of /); fi
filesystems=("$home_fs")
if [[ "$root_fs" != "$home_fs" ]]; then filesystems+=("$root_fs"); fi
declare -A used_before=() estimate=()
for fs in "${filesystems[@]}"; do
    used_before[$fs]=$(used_on "$fs")
    estimate[$fs]=0
done
df -h --output=source,fstype,size,used,avail,target -- "${filesystems[@]}"

note=''
run() {
    if $apply; then
        "$@"
    else
        printf 'Would run: '; printf '%q ' "$@"
        if [[ -n "$note" ]]; then printf ' # %s' "$note"; fi
        printf '\n'
    fi
}
declare -A selected=([caches]=0 [tools]=0 [system]=0) items=([caches]=0 [tools]=0 [system]=0)
category=caches target_fs=$home_fs
count_bytes() {
    selected[$category]=$(( ${selected[$category]} + $1 ))
    items[$category]=$(( ${items[$category]} + 1 ))
    estimate[$target_fs]=$(( ${estimate[$target_fs]} + $1 ))
}
removed=0
# True when a parent directory of the path is a symlink.
behind_symlink() {
    [[ "$(realpath -e "$(dirname "$1")")" != "$(dirname "$1")" ]]
}
remove_path() {
    local path=$1 bytes
    if [[ -e "$path" || -L "$path" ]]; then
        # Never follow a symlinked parent out of the home directory; skip it and keep going.
        if behind_symlink "$path"; then
            echo "Skipping $path: a parent directory is a symlink." >&2
            return 0
        fi
        bytes=$(size_of "$path")
        bytes=${bytes:-0}
        count_bytes "$bytes"
        note=$(human "$bytes") run rm -rf -- "$path"
        if $apply; then
            removed=$((removed + bytes))
            echo "Removed $path ($(human "$bytes"))"
        fi
    fi
}
if $caches; then
    category=caches target_fs=$home_fs
    for item in .cache/Homebrew/{downloads,api,bootsnap} .cache/pip .npm/{_cacache,_npx} \
        .vscode-server/{data/CachedExtensionVSIXs,data/logs}; do
        remove_path "$home/$item"
    done
    if command -v uv >/dev/null; then
        cache=$(uv cache dir 2>/dev/null || true)
        bytes=0
        # uv reports the cache under $HOME as given. Judge it under the resolved home, as the other caches.
        if [[ "$cache" == "$HOME"/* ]]; then cache="$home/${cache#"$HOME"/}"; fi
        if [[ -n "$cache" && -d "$cache" ]]; then
            # uv cleans the directory it reports, wherever a symlink leads. Apply the rule of remove_path.
            if behind_symlink "$cache" || [[ -L "$cache" ]]; then
                echo "Skipping the uv cache $cache: it or a parent directory is a symlink." >&2
            else
                bytes=$(size_of "$cache")
            fi
        fi
        bytes=${bytes:-0}
        # A missing cache is not an item to clean.
        if (( bytes > 0 )); then
            count_bytes "$bytes"
            note="uv cache $(human "$bytes")" run uv cache clean
        fi
    fi
fi
if $tools; then
    category=tools target_fs=$home_fs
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
    category=system target_fs=$root_fs
    # Estimates: downloaded packages, disabled snap revisions and journal size above the limit.
    # A missing archive folder counts as 0 bytes instead of stopping the run under pipefail.
    bytes=$( { find /var/cache/apt/archives -maxdepth 1 -type f -name '*.deb' -printf '%b\n' 2>/dev/null || true; } |
        awk '{ s += $1 * 512 } END { print s + 0 }')
    count_bytes "$bytes"
    note="package archives $(human "$bytes")" run sudo apt-get clean
    note='not estimated' run sudo apt-get autoremove --purge
    if command -v snap >/dev/null; then
        while read -r name revision; do
            bytes=$(stat -c '%b * %B' "/var/lib/snapd/snaps/${name}_${revision}.snap" 2>/dev/null || echo 0)
            bytes=$((bytes))
            count_bytes "$bytes"
            note="snap $(human "$bytes")" run sudo snap remove "$name" --revision="$revision"
        done < <(LC_ALL=C snap list --all 2>/dev/null | awk 'NR>1 && $NF=="disabled" {print $1,$3}')
    fi
    bytes=$(size_of /var/log/journal)
    bytes=${bytes:-0}
    bytes=$(( bytes > 104857600 ? bytes - 104857600 : 0 ))
    count_bytes "$bytes"
    note="journal above 100 MiB $(human "$bytes")" run sudo journalctl --vacuum-size=100M
fi

total=$(( selected[caches] + selected[tools] + selected[system] ))
if $apply; then echo 'Space summary (applied)'; else echo 'Space summary (preview)'; fi
for name in caches tools system; do
    case "$name" in caches) on=$caches ;; tools) on=$tools ;; *) on=$system ;; esac
    if $on; then printf '  %-7s %10s selected in %d item(s)\n' "$name" "$(human "${selected[$name]}")" "${items[$name]}"; fi
done
if $apply; then
    printf 'Removed paths: %d bytes (%s), measured before removal.\n' "$removed" "$(human "$removed")"
    for fs in "${filesystems[@]}"; do
        after=$(used_on "$fs")
        freed=$(( ${used_before[$fs]} - after ))
        if (( freed >= 0 )); then change="$(human "$freed") freed"; else change="$(human $(( -freed ))) more in use"; fi
        printf 'Filesystem %s: %s used before, %s used after (%s).\n' \
            "$fs" "$(human "${used_before[$fs]}")" "$(human "$after")" "$change"
    done
    if [[ -n "${WSL_DISTRO_NAME:-}" ]]; then
        root_source=$(df --output=source -- / | awk 'NR == 2 { print $1 }')
        for fs in "${filesystems[@]}"; do
            # The distro root lives in ext4.vhdx. tmpfs and attached disks release space directly.
            if [[ "$(df --output=source -- "$fs" | awk 'NR == 2 { print $1 }')" == "$root_source" ]]; then
                echo 'WSL keeps freed blocks inside ext4.vhdx until the disk is compacted from Windows.'
                break
            fi
        done
    fi
else
    printf 'Estimated reclaimable: %d bytes (%s).' "$total" "$(human "$total")"
    if $system; then printf ' Package removal is not estimated.'; fi
    printf '\n'
    for fs in "${filesystems[@]}"; do
        after=$(( ${used_before[$fs]} > ${estimate[$fs]} ? ${used_before[$fs]} - ${estimate[$fs]} : 0 ))
        printf 'Filesystem %s: %s used now, about %s after cleanup.\n' \
            "$fs" "$(human "${used_before[$fs]}")" "$(human "$after")"
    done
    echo 'Preview complete. No files were removed.'
fi
