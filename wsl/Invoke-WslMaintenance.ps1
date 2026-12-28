[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
param(
    [ValidatePattern('^[\w][\w.-]*$')][string]$Distro = 'Ubuntu',
    [switch]$Apply,
    [switch]$Compact,
    [ValidateSet('DiskPart','OptimizeVhd')][string]$Method = 'DiskPart'
)
$ErrorActionPreference = 'Stop'
$clean = Join-Path $PSScriptRoot 'ubuntu-clean\ubuntu-clean.sh'
$compactScript = Join-Path $PSScriptRoot 'compact-vhdx\Compact-WslDisk.ps1'
if (!(Test-Path -LiteralPath $clean)) {
    $clean = Join-Path $PSScriptRoot 'ubuntu-clean.sh'
    $compactScript = Join-Path $PSScriptRoot 'Compact-WslDisk.ps1'
}
if ($Compact -and !$Apply) { throw 'Use -Apply with -Compact after reviewing a preview.' }
if ($Compact -and $env:WSL_INTEROP) { throw 'Run compaction from a separate Windows terminal.' }
if ($Compact) { & $compactScript -Distro $Distro -Method $Method -WhatIf }
# Start a session to translate the path and inspect the selected distro.
$linuxPath = (& wsl.exe -d $Distro --exec wslpath -a $clean | Out-String).Replace([string][char]0,'').Trim()
if ($LASTEXITCODE -or !$linuxPath.StartsWith('/')) { throw 'Cannot locate the cleanup script in WSL.' }
& wsl.exe -d $Distro --exec bash $linuxPath --dry-run --caches
if ($LASTEXITCODE) { throw 'Cleanup preview failed.' }
Write-Host 'Running distributions'
& wsl.exe --list --running --quiet
if ($LASTEXITCODE) { throw 'Cannot inspect running distributions.' }
Write-Host "Processes in $Distro"
& wsl.exe -d $Distro --exec ps -eo pid,comm --sort=-pcpu
if ($LASTEXITCODE) { throw 'Process inspection failed.' }
if (!$Apply -or !$PSCmdlet.ShouldProcess($Distro, 'Remove the previewed user caches')) { return }
& wsl.exe -d $Distro --exec bash $linuxPath --apply --caches
if ($LASTEXITCODE) { throw 'Cleanup failed. Skipping compaction.' }
if ($Compact) {
    # A second prompt makes the global shutdown explicit.
    & $compactScript -Distro $Distro -Method $Method -Confirm
}
