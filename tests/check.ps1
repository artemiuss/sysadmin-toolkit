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
