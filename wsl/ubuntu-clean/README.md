# Ubuntu cleanup

Run as a regular user. Defaults to a preview of user caches. Select categories explicitly to change scope.

```bash
bash ubuntu-clean.sh --dry-run --all
bash ubuntu-clean.sh --apply --caches
bash ubuntu-clean.sh --apply --tools
```

- `--caches` covers selected Homebrew, pip, npm, VS Code Server and uv caches and VS Code Server logs.
- `--tools` removes older Claude versions and ChatGPT VS Code Server extensions only when the active installation can be identified. Extension detection requires jq.
- `--system` uses sudo for apt cleanup, package removal, disabled snap revisions and journal vacuuming to 100 MB. Review the package list before agreeing.
- `--all` selects all three categories.

The preview prints commands. Review the paths before applying. To shrink the virtual disk afterward, see [WSL compaction](../compact-vhdx/).

Combining `--dry-run` and `--apply` fails before cleanup. The script also refuses to remove a cache through a symlinked parent directory.

## Verification

The preview reports allocated bytes for the selected paths. The estimate excludes package-manager and system jobs. Hard links and files still open can affect actual savings.

![Cache preview with estimated bytes](../../docs/images/cleanup.png)
