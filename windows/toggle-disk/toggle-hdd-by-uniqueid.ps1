[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName='Change')]
param (
    [Parameter(Mandatory = $true, ParameterSetName='Change')]
    [ValidateSet("enable", "disable")]
    [string]$action,

    [Parameter(Mandatory = $true, ParameterSetName='Change')]
    [string]$uniqueId,
    [Parameter(Mandatory = $true, ParameterSetName='List')][switch]$List
)

$ErrorActionPreference = 'Stop'
if ($List) {
    Get-Disk | Select-Object Number,IsOffline,IsBoot,IsSystem,@{Name='GiB';Expression={[math]::Round($_.Size / 1GB,1)}}
    return
}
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
