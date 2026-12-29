[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
param(
    [switch]$Status,
    [string]$Distro = 'Ubuntu',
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

if (!$Status -and !$WhatIfPreference -and (Test-LaunchedFromWsl)) {
    throw 'Run compaction from a Windows terminal outside WSL. Shutting down WSL would end this session.'
}
$entries = @(Get-ChildItem HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss |
    Get-ItemProperty | Where-Object { $_.DistributionName -eq $Distro -and $_.Version -eq 2 })
if ($entries.Count -ne 1) { throw 'Expected one registered WSL2 distribution.' }
$file = Get-Item -LiteralPath (Join-Path $entries[0].BasePath 'ext4.vhdx')
if ($file.PSIsContainer) { throw 'Expected a VHDX file.' }
if ($Status) {
    [pscustomobject]@{ Distro=$Distro; Disk=$file.Name; FileBytes=$file.Length; FileGiB=[math]::Round($file.Length / 1GB,2); Method=$Method }
    return
}
if ($Method -eq 'OptimizeVhd') { Get-Command Optimize-VHD -ErrorAction Stop | Out-Null }
if (-not $PSCmdlet.ShouldProcess($file.FullName, 'Shut down ALL WSL distributions and compact disk')) { return }
if (-not (Test-ToolkitAdministrator)) { throw 'Administrator required.' }
$before = $file.Length
# Show tool output as it arrives and keep the pipeline for the result object, so callers that
# capture it still see progress and the DiskPart error text. wsl.exe writes UTF-16 here.
wsl.exe --shutdown | ForEach-Object { Write-Host ([string]$_).Replace([string][char]0, '') }
if ($LASTEXITCODE) { throw 'WSL shutdown failed.' }
if ($Method -eq 'DiskPart') {
    @("select vdisk file=""$($file.FullName)""", 'compact vdisk', 'exit') | diskpart.exe | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE) { throw 'DiskPart failed. See its output above.' }
} else {
    Optimize-VHD -Path $file.FullName -Mode Full | ForEach-Object { Write-Host $_ }
}
$file.Refresh()
[pscustomobject]@{
    Distro = $Distro; BeforeBytes = $before; AfterBytes = $file.Length
    ReclaimedBytes = $before - $file.Length; ReclaimedGiB = [math]::Round(($before - $file.Length) / 1GB, 2)
}
