# Ubuntu cleanup

Run as a regular user. Defaults to a preview of user caches. Select categories explicitly to change scope.

```bash
bash ubuntu-clean.sh --dry-run --all
bash ubuntu-clean.sh --apply --caches
bash ubuntu-clean.sh --apply --tools
```

- `--caches` covers selected Homebrew, pip, npm, VS Code Server and uv caches and VS Code Server logs.
- `--tools` removes older Claude versions and ChatGPT VS Code Server extensions only when the active installation can be identified. Extension detection requires jq.
- `--system` uses sudo for apt cleanup, package removal, disabled snap revisions and journal vacuuming to 100 MiB. Review the package list before agreeing.
- `--all` selects all three categories.

The preview prints commands. Review the paths before applying. To shrink the virtual disk afterward, see [WSL compaction](../compact-vhdx/).

Combining `--dry-run` and `--apply` fails before cleanup. The script never removes a cache through a symlinked parent directory, and never runs `uv cache clean` when the uv cache is a symlink or sits behind one. It skips that path with a warning and cleans the rest. A missing uv cache is not listed.

## Verification

The preview prints the allocated size of each selected path, a summary per category and the expected usage of each affected filesystem. System jobs estimate package archives, disabled snap revisions and journal data above 100 MiB. Package removal is not estimated. Hard links and files still open can affect actual savings.

![Cache preview with sizes in a disposable home](../../docs/images/cleanup.png)

With `--apply` the script measures each path before removal and compares `df` usage before and after. Inside WSL, space freed on the distro disk stays in `ext4.vhdx` until [compaction](../compact-vhdx/). The script prints a reminder in that case. tmpfs and attached disks release space directly.

![Applied cleanup with measured space](../../docs/images/freed.png)
