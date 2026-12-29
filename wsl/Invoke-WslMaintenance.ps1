[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
param(
    [ValidatePattern('^[\w][\w.-]*$')][string]$Distro = 'Ubuntu',
    [switch]$Apply,
    [switch]$Compact,
    [ValidateSet('DiskPart','OptimizeVhd')][string]$Method = 'DiskPart'
)
$ErrorActionPreference = 'Stop'

# WSL does not pass WSL_INTEROP to Windows programs, so also look for wsl.exe among the parents.
function Test-LaunchedFromWsl {
    if ($env:WSL_INTEROP -or $env:WSL_DISTRO_NAME) { return $true }
    $process = Get-CimInstance Win32_Process -Filter "ProcessId=$PID" -ErrorAction SilentlyContinue
    for ($depth = 0; $process -and $depth -lt 12; $depth++) {
        if ($process.Name -in 'wsl.exe', 'wslhost.exe', 'wslrelay.exe') { return $true }
        $parentId = $process.ParentProcessId
        if (!$parentId -or $parentId -eq $process.ProcessId) { break }
        $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$parentId" -ErrorAction SilentlyContinue
        # A parent that started later reused the PID of an exited process.
        if (!$parent -or ($parent.CreationDate -and $process.CreationDate -and $parent.CreationDate -gt $process.CreationDate)) { break }
        $process = $parent
    }
    return $false
}

# The string 'Administrator' names the built-in account, so check the group through the enum.
function Test-ToolkitAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Compare the size of ext4.vhdx with the bytes in use inside the distro.
function Show-CompactionEstimate {
    param([string]$When)
    try {
        $disk = & $compactScript -Distro $Distro -Method $Method -Status
        $text = (& wsl.exe -d $Distro --exec df -B1 --output=used / | Out-String).Replace([string][char]0, '')
        $used = [int64](($text.Trim() -split '\s+')[-1])
        if ($LASTEXITCODE -or $used -le 0) { throw 'df failed' }
        $reclaimable = [math]::Max([int64]0, [int64]$disk.FileBytes - $used)
        Write-Host ("WSL disk {0}: ext4.vhdx is {1:N1} GiB on Windows, {2:N1} GiB is in use inside {3}. Compaction could return up to about {4:N1} GiB." -f
            $When, ($disk.FileBytes / 1GB), ($used / 1GB), $Distro, ($reclaimable / 1GB))
    }
    catch {
        Write-Warning "Compaction estimate unavailable: $($_.Exception.Message)"
    }
}

$clean = Join-Path $PSScriptRoot 'ubuntu-clean\ubuntu-clean.sh'
$compactScript = Join-Path $PSScriptRoot 'compact-vhdx\Compact-WslDisk.ps1'
if (!(Test-Path -LiteralPath $clean)) {
    $clean = Join-Path $PSScriptRoot 'ubuntu-clean.sh'
    $compactScript = Join-Path $PSScriptRoot 'Compact-WslDisk.ps1'
}
if ($Compact -and !$Apply) { throw 'Use -Apply with -Compact after reviewing a preview.' }
if ($Compact -and (Test-LaunchedFromWsl)) { throw 'Run compaction from a separate Windows terminal, not from WSL.' }
# The compaction preview below skips the elevation check, so fail before any cleanup.
# A -WhatIf run cleans and compacts nothing, so it needs no elevation.
if ($Compact -and !$WhatIfPreference -and !(Test-ToolkitAdministrator)) { throw 'Administrator required for compaction. Run from an elevated Windows PowerShell.' }
if ($Compact) { & $compactScript -Distro $Distro -Method $Method -WhatIf }
# Start a session to translate the path and inspect the selected distro.
$linuxPath = (& wsl.exe -d $Distro --exec wslpath -a $clean | Out-String).Replace([string][char]0,'').Trim()
if ($LASTEXITCODE -or !$linuxPath.StartsWith('/')) { throw 'Cannot locate the cleanup script in WSL.' }
& wsl.exe -d $Distro --exec bash $linuxPath --dry-run --caches
if ($LASTEXITCODE) { throw 'Cleanup preview failed.' }
Show-CompactionEstimate -When 'before cleanup'
# wsl.exe writes UTF-16 here; drop the NUL bytes instead of printing spaced letters.
$running = (& wsl.exe --list --running --quiet | Out-String).Replace([string][char]0, '').Trim()
if ($LASTEXITCODE) { throw 'Cannot inspect running distributions.' }
Write-Host 'Running distributions'
Write-Host $running
Write-Host "Processes in $Distro"
& wsl.exe -d $Distro --exec ps -eo pid,comm --sort=-pcpu
if ($LASTEXITCODE) { throw 'Process inspection failed.' }
if (!$Apply -or !$PSCmdlet.ShouldProcess($Distro, 'Remove the previewed user caches')) { return }
& wsl.exe -d $Distro --exec bash $linuxPath --apply --caches
if ($LASTEXITCODE) { throw 'Cleanup failed. Skipping compaction.' }
Show-CompactionEstimate -When 'after cleanup'
if ($Compact) {
    # A second prompt makes the global shutdown explicit.
    $result = & $compactScript -Distro $Distro -Method $Method -Confirm
    if ($result) {
        $result
        Write-Host ('Compaction returned {0:N2} GiB to Windows ({1:N1} GiB -> {2:N1} GiB).' -f
            ($result.ReclaimedBytes / 1GB), ($result.BeforeBytes / 1GB), ($result.AfterBytes / 1GB))
    }
}
