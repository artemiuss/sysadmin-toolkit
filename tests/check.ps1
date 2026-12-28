$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
Get-ChildItem -LiteralPath $root -Recurse -Filter '*.ps1' | ForEach-Object {
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$errors)
    if ($errors) { throw $errors[0] }
}
function Get-Disk { $disks }
function Set-Disk { throw 'Unexpected disk operation' }
$tool = Join-Path $root 'windows\toggle-disk\toggle-hdd-by-uniqueid.ps1'
$disks = @([pscustomobject]@{ UniqueId='test'; IsBoot=$true; IsSystem=$false; IsOffline=$false; Number=1 })
try { & $tool -action disable -uniqueId test; throw 'Boot disk accepted' }
catch { if ($_.Exception.Message -notlike 'Refusing*') { throw } }
$disks[0].IsBoot = $false
& $tool -action enable -uniqueId test
& $tool -action disable -uniqueId test -WhatIf
$disks += $disks[0]
try { & $tool -action disable -uniqueId test; throw 'Duplicate ID accepted' }
catch { if ($_.Exception.Message -notlike 'Expected exactly*') { throw } }
'Toolkit checks passed'

# Exercise real distribution selection with synthetic registry entries.
# Trap native programs so even a regression cannot shut down WSL on a developer PC.
function Get-ChildItem { $entriesForTest }
function Get-ItemProperty { process { $_ } }
function Get-Item { [pscustomobject]@{ FullName='C:\sample\ext4.vhdx'; PSIsContainer=$false } }
function wsl.exe { throw 'Unexpected shutdown' }
function diskpart.exe { throw 'Unexpected compaction' }
$compact = Join-Path $root 'wsl\compact-vhdx\Compact-WslDisk.ps1'
$entriesForTest = @([pscustomobject]@{ DistributionName='Fixture'; Version=1; BasePath='C:\sample' })
try { & $compact -Distro Fixture -WhatIf; throw 'WSL1 accepted' }
catch { if ($_.Exception.Message -notlike 'Expected one registered*') { throw } }
$entriesForTest[0].Version = 2
& $compact -Distro Fixture -WhatIf
$entriesForTest += $entriesForTest[0]
try { & $compact -Distro Fixture -WhatIf; throw 'Duplicate distro accepted' }
catch { if ($_.Exception.Message -notlike 'Expected one registered*') { throw } }
'Compaction preview checks passed'
