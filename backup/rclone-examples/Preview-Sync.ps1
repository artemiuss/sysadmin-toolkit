[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][ValidatePattern('^\w[\w-]*:.+')][string]$Remote,
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $Source -PathType Container)) { throw 'Source folder not found.' }
$options = @('sync', (Get-Item -LiteralPath $Source).FullName, $Remote, '--exclude', '*.log',
    '--exclude', '.tmp.drivedownload/**', '--exclude', '.tmp.driveupload/**', '--progress')
if ($WhatIfPreference) {
    [pscustomobject]@{ Remote=$Remote; Mode=if ($Apply) { 'Sync' } else { 'Dry run' }; Excludes='*.log and Drive temporary folders' }
    return
}
if (!$Apply) { $options += '--dry-run' }
elseif (!$PSCmdlet.ShouldProcess($Remote, 'Synchronize and delete destination-only files')) { return }
& rclone @options
if ($LASTEXITCODE) { throw "rclone failed with exit code $LASTEXITCODE" }
