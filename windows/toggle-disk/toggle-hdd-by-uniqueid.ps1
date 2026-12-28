[CmdletBinding(SupportsShouldProcess)]
param (
    [Parameter(Mandatory = $true)]
    [ValidateSet("enable", "disable")]
    [string]$action,

    [Parameter(Mandatory = $true)]
    [string]$uniqueId
)

$ErrorActionPreference = 'Stop'
$matchesById = @(Get-Disk | Where-Object { $_.UniqueId -eq $uniqueId })
if ($matchesById.Count -ne 1) { throw 'Expected exactly one matching disk.' }
$targetDisk = $matchesById[0]

if ($targetDisk.IsBoot -or $targetDisk.IsSystem) { throw 'Refusing to change boot or system disk.' }
$offline = $action -eq 'disable'
if ($targetDisk.IsOffline -eq $offline) { Write-Output 'Disk is already in the requested state.'; return }
if ($PSCmdlet.ShouldProcess("Disk $($targetDisk.Number)", $action)) {
    Set-Disk -Number $targetDisk.Number -IsOffline $offline
    if ((Get-Disk -Number $targetDisk.Number).IsOffline -ne $offline) { throw 'Disk state check failed.' }
}
