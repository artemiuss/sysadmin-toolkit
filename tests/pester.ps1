# Runs every Pester suite in the current PowerShell edition. Needs Pester 5.7 or later.
# -ModulePath points at a folder filled by Save-PSResource, so nothing is installed.
param([string]$ModulePath, [switch]$Detailed)
$ErrorActionPreference = 'Stop'
if ($ModulePath) { $env:PSModulePath = $ModulePath + [IO.Path]::PathSeparator + $env:PSModulePath }
Import-Module Pester -MinimumVersion 5.7 -MaximumVersion 5.99
$config = New-PesterConfiguration
$config.Run.Path = $PSScriptRoot
$config.Run.PassThru = $true
$config.Output.Verbosity = if ($Detailed) { 'Detailed' } else { 'Normal' }
$result = Invoke-Pester -Configuration $config
'Pester {0} in PowerShell {1} {2}: {3} passed, {4} failed, {5} skipped' -f (Get-Module Pester).Version,
    $PSVersionTable.PSVersion, $PSVersionTable.PSEdition, $result.PassedCount, $result.FailedCount, $result.SkippedCount
if ($result.Result -ne 'Passed' -or $result.PassedCount -eq 0) { throw 'Pester failed.' }
