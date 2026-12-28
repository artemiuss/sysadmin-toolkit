[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
param(
    [switch]$Status,
    [string]$Distro = 'Ubuntu',
    [ValidateSet('DiskPart','OptimizeVhd')][string]$Method = 'DiskPart'
)

$ErrorActionPreference = 'Stop'
$entries = @(Get-ChildItem HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss |
    Get-ItemProperty | Where-Object { $_.DistributionName -eq $Distro -and $_.Version -eq 2 })
if ($entries.Count -ne 1) { throw 'Expected one registered WSL2 distribution.' }
$file = Get-Item -LiteralPath (Join-Path $entries[0].BasePath 'ext4.vhdx')
if ($file.PSIsContainer) { throw 'Expected a VHDX file.' }
if ($Status) {
    [pscustomobject]@{ Distro=$Distro; Disk=$file.Name; FileGiB=[math]::Round($file.Length / 1GB,2); Method=$Method }
    return
}
if ($Method -eq 'OptimizeVhd') { Get-Command Optimize-VHD -ErrorAction Stop | Out-Null }
if (-not $PSCmdlet.ShouldProcess($file.FullName, 'Shut down ALL WSL distributions and compact disk')) { return }
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$identity).IsInRole('Administrator')) { throw 'Administrator required.' }
$before = $file.Length
wsl.exe --shutdown
if ($LASTEXITCODE) { throw 'WSL shutdown failed.' }
if ($Method -eq 'DiskPart') {
    @("select vdisk file=""$($file.FullName)""", 'compact vdisk', 'exit') | diskpart.exe
    if ($LASTEXITCODE) { throw 'DiskPart failed.' }
} else {
    Optimize-VHD -Path $file.FullName -Mode Full
}
$file.Refresh()
[pscustomobject]@{ Distro=$Distro; BeforeBytes=$before; AfterBytes=$file.Length }
