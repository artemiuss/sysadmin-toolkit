# Exercise the same compression, verification and rotation path with disposable data.
[CmdletBinding()]
param([string]$Scratch = $env:TEMP)
$ErrorActionPreference = 'Stop'
$dir = Join-Path $Scratch ("profile-test-" + [guid]::NewGuid())
$source = Join-Path $dir 'source'
$backup = Join-Path $dir 'archives'
$restore = Join-Path $dir 'restored'
$originalTemp = $env:TEMP
$sevenZip = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
if (!(Test-Path -LiteralPath $sevenZip)) { throw '7-Zip is required.' }
New-Item -ItemType Directory -Path $dir | Out-Null
try {
    $env:TEMP = $dir
    New-Item -ItemType Directory -Path $source,$backup | Out-Null
    Copy-Item (Join-Path $PSScriptRoot 'simple-profile-backup.ps1') $dir
    $child = 'folder with spaces\test-' + [char]0x03A9 + '.txt'
    $file = Join-Path $source $child
    New-Item -ItemType Directory -Path (Split-Path $file) | Out-Null
    [IO.File]::WriteAllText($file, 'restore this file')
    [IO.File]::WriteAllText((Join-Path $source 'omit.tmp'), 'skip')
    $old = Join-Path $backup 'Profile_2000-01-01_00-00-00.zip'
    [IO.File]::WriteAllText($old, 'previous')
    $unrelated = Join-Path $backup 'Profile_unrelated.zip'
    [IO.File]::WriteAllText($unrelated, 'keep')
    & (Join-Path $dir 'simple-profile-backup.ps1') -SourceDirectory $source -Destination $backup -Exclude '*.tmp' -Keep 1 -NoPopup
    if ((Test-Path $old) -or !(Test-Path $unrelated)) { throw 'Retention check failed.' }
    $archive = @(Get-ChildItem -LiteralPath $backup -Filter 'Profile_2*.zip')
    if ($archive.Count -ne 1) { throw 'Expected a single archive.' }
    & $sevenZip x $archive[0].FullName "-o$restore" '-bso0'
    if ($LASTEXITCODE) { throw 'Extraction failed.' }
    $expected = (Get-FileHash -LiteralPath $file).Hash
    $actual = (Get-FileHash -LiteralPath (Join-Path $restore $child)).Hash
    if ($actual -ne $expected -or (Test-Path (Join-Path $restore 'omit.tmp'))) { throw 'Restored files differ.' }
    'Passed: ZIP creation, verification, retention, exclusions and SHA-256 restore.'
} finally {
    $env:TEMP = $originalTemp
    Remove-Item -LiteralPath $dir -Force -Recurse
}
