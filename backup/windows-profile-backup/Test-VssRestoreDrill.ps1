#Requires -Version 5.1
<#
.SYNOPSIS
Back up a disposable profile through VSS, restore it into an empty folder and compare SHA-256 digests.

.DESCRIPTION
Builds a small fake profile in a new folder below -Scratch and keeps one file open without sharing.
A direct backup of that tree must fail on the locked file. The real profile mode of
simple-profile-backup.ps1 then archives the fake profile from a VSS snapshot while the file is
still locked. The archive is extracted into a new empty folder and compared with the source by
relative path, size and SHA-256. Shadow copies are listed before and after; only a snapshot
recorded by this run is removed. Needs elevated Windows PowerShell 5.1.

-SkipVss runs the same comparison without a snapshot and without elevation to check the harness.
-VerifyReport re-checks a saved JSON report and needs no elevation.
#>
[CmdletBinding(DefaultParameterSetName = 'Drill')]
param(
    [Parameter(ParameterSetName = 'Drill')][string]$Scratch = $env:TEMP,
    [Parameter(ParameterSetName = 'Drill')][string]$ReportPath,
    [Parameter(ParameterSetName = 'Drill')][switch]$SkipVss,
    [Parameter(ParameterSetName = 'Drill')][switch]$KeepFiles,
    [Parameter(ParameterSetName = 'Verify', Mandatory)][string]$VerifyReport
)
$ErrorActionPreference = 'Stop'

function Get-LongPath([string]$Path) {
    if ($Path.StartsWith('\\?\')) { return $Path }
    if ($Path.StartsWith('\\')) { return '\\?\UNC\' + $Path.Substring(2) }
    return '\\?\' + $Path
}

function Get-Sha256([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Get-FileSha256([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::Open((Get-LongPath $Path), 'Open', 'Read', 'Read')
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') }
    finally { $stream.Dispose(); $sha.Dispose() }
}

function Write-Step([string]$Message) {
    Write-Host "[drill] $Message"
}

# Exclude: Always = built-in or -Exclude pattern; Profile = only in profile mode (OneDrive folder).
function New-DrillFixture {
    param([Parameter(Mandatory)][string]$Root)
    $utf8 = New-Object Text.UTF8Encoding($false)
    $omega = [string][char]0x03A9
    $cjk = -join [char[]](0x6587, 0x4EF6)
    $cyrillic = -join [char[]](0x041E, 0x0442, 0x0447, 0x0451, 0x0442)
    $deep = 'Deep'
    for ($i = 1; $i -le 6; $i++) { $deep += '\level-{0:D2}-{1}' -f $i, ('x' * 32) }
    $random = New-Object Random 42
    $photo = New-Object byte[] 262144
    $random.NextBytes($photo)
    $mailbox = New-Object byte[] 65536
    $random.NextBytes($mailbox)
    $entries = @(
        @{ Path = 'Documents\report.txt'; Data = $utf8.GetBytes(('Quarterly report line' + "`r`n") * 400) }
        @{ Path = "Documents\$cyrillic.txt"; Data = $utf8.GetBytes("Cyrillic name $cyrillic") }
        @{ Path = "Documents\$omega $cjk\notes-$omega$cjk.txt"; Data = $utf8.GetBytes("Greek and CJK $omega $cjk") }
        @{ Path = 'Documents\[brackets] & $dollar (1).txt'; Data = $utf8.GetBytes('wildcard characters') }
        @{ Path = 'Documents\hidden-readonly.txt'; Data = $utf8.GetBytes('hidden and read-only'); Attributes = 'Hidden, ReadOnly' }
        @{ Path = 'Documents\old-timestamp.txt'; Data = $utf8.GetBytes('last written in 2001'); Time = New-Object DateTime 2001, 2, 3, 4, 5, 6, ([DateTimeKind]::Utc) }
        @{ Path = 'Pictures\photo.bin'; Data = $photo }
        @{ Path = 'Desktop\empty.txt'; Data = New-Object byte[] 0 }
        @{ Path = "$deep\deep-file.txt"; Data = $utf8.GetBytes('beyond MAX_PATH') }
        @{ Path = 'AppData\Local\Mail\mailbox.pst'; Data = $mailbox; Locked = $true }
        @{ Path = 'AppData\Local\Temp\cache.bin'; Data = $utf8.GetBytes('temporary'); Exclude = 'Always' }
        @{ Path = 'AppData\Local\Microsoft\WindowsApps\alias.exe'; Data = $utf8.GetBytes('alias'); Exclude = 'Always' }
        @{ Path = 'AppData\Roaming\App\LOCK'; Data = $utf8.GetBytes('lock'); Exclude = 'Always' }
        @{ Path = 'AppData\Roaming\App\state.lock'; Data = $utf8.GetBytes('lock'); Exclude = 'Always' }
        @{ Path = 'AppData\Roaming\Browser\SingletonLock'; Data = $utf8.GetBytes('lock'); Exclude = 'Always' }
        @{ Path = 'Downloads\partial.tmp'; Data = $utf8.GetBytes('custom exclusion'); Exclude = 'Always' }
        @{ Path = 'OneDrive\synced.txt'; Data = $utf8.GetBytes('kept in the cloud'); Exclude = 'Profile' }
    )
    $base = $Root.TrimEnd('\')
    foreach ($entry in $entries) {
        $full = $base + '\' + $entry.Path
        [void][IO.Directory]::CreateDirectory((Get-LongPath $full.Substring(0, $full.LastIndexOf('\'))))
        [IO.File]::WriteAllBytes((Get-LongPath $full), [byte[]]$entry.Data)
        if ($entry.Time) { [IO.File]::SetLastWriteTimeUtc((Get-LongPath $full), $entry.Time) }
        if ($entry.Attributes) { [IO.File]::SetAttributes((Get-LongPath $full), [IO.FileAttributes]$entry.Attributes) }
        [pscustomobject]@{
            Path = $entry.Path; Bytes = $entry.Data.Length; Sha256 = Get-Sha256 ([byte[]]$entry.Data)
            Exclude = $entry.Exclude; Locked = [bool]$entry.Locked; Attributes = $entry.Attributes; Time = $entry.Time
        }
    }
    [void][IO.Directory]::CreateDirectory((Get-LongPath ($base + '\Desktop\Empty folder')))
}

function Get-DrillManifest {
    param([Parameter(Mandatory)][string]$Root)
    $prefix = (Get-LongPath $Root.TrimEnd('\')) + '\'
    foreach ($path in [IO.Directory]::EnumerateFiles($prefix, '*', [IO.SearchOption]::AllDirectories)) {
        $info = New-Object IO.FileInfo $path
        [pscustomobject]@{
            Path = $path.Substring($prefix.Length); Bytes = $info.Length; Sha256 = Get-FileSha256 $path
            Attributes = $info.Attributes; LastWriteTimeUtc = $info.LastWriteTimeUtc
        }
    }
}

# Paths are compared exactly, so a mangled Unicode name counts as missing plus extra.
function Compare-DrillManifest {
    param([object[]]$Expected = @(), [object[]]$Actual = @())
    $actualByPath = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($item in $Actual) { $actualByPath[$item.Path] = $item }
    $expectedPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $missing = @(); $changed = @()
    foreach ($item in $Expected) {
        [void]$expectedPaths.Add($item.Path)
        if (!$actualByPath.ContainsKey($item.Path)) { $missing += $item.Path; continue }
        $other = $actualByPath[$item.Path]
        if ($other.Bytes -ne $item.Bytes -or $other.Sha256 -ne $item.Sha256) { $changed += $item.Path }
    }
    $extra = @($Actual | Where-Object { !$expectedPaths.Contains($_.Path) } | ForEach-Object { $_.Path })
    [pscustomobject]@{ Missing = $missing; Extra = $extra; Changed = $changed }
}

function Invoke-DrillBackup {
    param([string]$Script, [hashtable]$Parameters, [hashtable]$Environment)
    $saved = @{}
    foreach ($name in $Environment.Keys) {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $Environment[$name], 'Process')
    }
    try { & $Script @Parameters }
    finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name], 'Process') }
    }
}

function Get-ShadowCopyId {
    @(Get-CimInstance -ClassName Win32_ShadowCopy -ErrorAction Stop | ForEach-Object { [string]$_.ID })
}

# Remove only snapshots that this run recorded and that did not exist before it started.
function Remove-DrillShadowCopy {
    param([string]$Marker, [string[]]$Before)
    $removed = @()
    if (!(Test-Path -LiteralPath $Marker)) { return $removed }
    foreach ($id in @(Get-Content -LiteralPath $Marker | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\{[0-9a-fA-F-]{36}\}$' })) {
        if ($Before -contains $id) { continue }
        $shadow = Get-CimInstance -ClassName Win32_ShadowCopy -Filter "ID='$id'" -ErrorAction SilentlyContinue
        if ($shadow) {
            Remove-CimInstance -InputObject $shadow
            $removed += $id
        }
    }
    return $removed
}

function Get-ShadowStorageInfo {
    param([string]$Path)
    $drive = $Path.Substring(0, 2)
    $volume = Get-CimInstance -ClassName Win32_Volume -Filter "DriveLetter='$drive'" -ErrorAction Stop
    $storage = @(Get-CimInstance -ClassName Win32_ShadowStorage -ErrorAction Stop | Where-Object { $_.Volume.DeviceID -eq $volume.DeviceID })
    if ($storage.Count -ne 1) { return [pscustomobject]@{ Drive = $drive; UsedBytes = $null; MaxBytes = $null } }
    [pscustomobject]@{ Drive = $drive; UsedBytes = [uint64]$storage[0].UsedSpace; MaxBytes = [uint64]$storage[0].MaxSpace }
}

function Remove-DrillDirectory([string]$Path) {
    if (!(Test-Path -LiteralPath $Path)) { return }
    $long = Get-LongPath $Path
    foreach ($file in [IO.Directory]::EnumerateFiles($long, '*', [IO.SearchOption]::AllDirectories)) {
        [IO.File]::SetAttributes($file, [IO.FileAttributes]::Normal)
    }
    [IO.Directory]::Delete($long, $true)
}

function Invoke-VssRestoreDrill {
    param([string]$Scratch, [string]$ReportPath, [switch]$SkipVss, [switch]$KeepFiles)
    $useVss = !$SkipVss
    $failures = New-Object 'System.Collections.Generic.List[string]'
    $sevenZip = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
    if (!(Test-Path -LiteralPath $sevenZip)) { throw 'Install 7-Zip in Program Files.' }
    $backupScript = Join-Path $PSScriptRoot 'simple-profile-backup.ps1'
    if (!(Test-Path -LiteralPath $backupScript)) { throw 'Keep simple-profile-backup.ps1 next to this script.' }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($useVss) {
        if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Run the VSS drill in Windows PowerShell 5.1 (powershell.exe).' }
        if (!$isAdmin) { throw 'Run the VSS drill from an elevated Windows PowerShell, or add -SkipVss to check the harness only.' }
    }
    $scratchRoot = (Resolve-Path -LiteralPath $Scratch).ProviderPath.TrimEnd('\')
    if ($useVss -and $scratchRoot -notmatch '^[A-Za-z]:\\') { throw 'Use a scratch folder on a local drive for VSS.' }
    if (!$ReportPath) { $ReportPath = Join-Path $scratchRoot ('vss-drill-report-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date)) }
    $drill = Join-Path $scratchRoot ('vss-drill-' + [guid]::NewGuid().ToString('N'))
    $profileDir = "$drill\profile"
    $tempDir = "$drill\tmp"
    $archiveDir = "$drill\archives"
    $controlDir = "$drill\control"
    $restoreDir = "$drill\restored"
    $marker = Join-Path $tempDir 'SimpleProfileBackup.shadow-id'
    $started = [DateTime]::UtcNow
    $report = [ordered]@{
        Tool = 'Test-VssRestoreDrill'; ReportVersion = 1; Mode = $(if ($useVss) { 'Vss' } else { 'Direct' })
        Result = 'Failed'; Failures = @(); StartedUtc = $started.ToString('o'); CompletedUtc = $null
        Environment = [ordered]@{
            Windows = [Environment]::OSVersion.Version.ToString(); PowerShell = $PSVersionTable.PSVersion.ToString()
            Edition = $PSVersionTable.PSEdition; SevenZip = (Get-Item -LiteralPath $sevenZip).VersionInfo.ProductVersion; Elevated = $isAdmin
        }
    }
    $lock = $null
    $shadowsBefore = @()
    New-Item -ItemType Directory -Path $drill, $profileDir, $tempDir, $archiveDir, $controlDir | Out-Null
    try {
        Copy-Item -LiteralPath $backupScript -Destination $drill
        $backupCopy = Join-Path $drill 'simple-profile-backup.ps1'
        Write-Step "Building a disposable profile in $(Split-Path $drill -Leaf)"
        $fixture = @(New-DrillFixture -Root $profileDir)
        $lockedEntry = @($fixture | Where-Object { $_.Locked })[0]
        $lock = [IO.File]::Open((Get-LongPath "$profileDir\$($lockedEntry.Path)"), 'Open', 'ReadWrite', 'None')
        $report.Fixture = [ordered]@{
            Files = $fixture.Count; Bytes = ($fixture | Measure-Object Bytes -Sum).Sum; LockedFile = $lockedEntry.Path
            LongestPathChars = ($fixture | ForEach-Object { "$profileDir\$($_.Path)".Length } | Measure-Object -Maximum).Maximum
        }

        Write-Step 'Control: a direct backup while a file is held open must fail'
        $controlError = $null
        try {
            Invoke-DrillBackup -Script $backupCopy -Environment @{ TEMP = $tempDir; TMP = $tempDir } -Parameters @{
                SourceDirectory = $profileDir; Destination = $controlDir; Exclude = @('*.tmp'); NoPopup = $true
            }
        }
        catch { $controlError = $_.Exception.Message }
        $controlArchives = @(Get-ChildItem -LiteralPath $controlDir -File)
        $report.Control = [ordered]@{ BlockedByLockedFile = ([bool]$controlError -and $controlArchives.Count -eq 0); Error = $controlError }
        if (!$report.Control.BlockedByLockedFile) {
            $failures.Add('The direct backup did not fail on the locked file, so the drill cannot show that VSS read it.')
        }

        if ($useVss) {
            $shadowsBefore = @(Get-ShadowCopyId)
            try { $storage = Get-ShadowStorageInfo -Path $scratchRoot }
            catch { $storage = [pscustomobject]@{ Drive = $scratchRoot.Substring(0, 2); UsedBytes = $null; MaxBytes = $null; Error = $_.Exception.Message } }
            $report.ShadowStorage = $storage
            if ($storage.MaxBytes -and $storage.MaxBytes -lt [uint64]::MaxValue -and ([double]$storage.MaxBytes - [double]$storage.UsedBytes) -lt 1GB) {
                throw 'Less than 1 GiB of shadow storage is free. A new snapshot could purge restore points. Check vssadmin list shadowstorage.'
            }
            Write-Step 'Backing up the disposable profile from a VSS snapshot while the file stays locked'
            Invoke-DrillBackup -Script $backupCopy -Parameters @{ Destination = $archiveDir; Keep = 1; Exclude = @('*.tmp'); NoPopup = $true } -Environment @{
                USERPROFILE = $profileDir; TEMP = $tempDir; TMP = $tempDir; OneDrive = "$profileDir\OneDrive"
            }
            $lock.Dispose(); $lock = $null
            $shadowsAfter = @(Get-ShadowCopyId)
            $leftBehind = @($shadowsAfter | Where-Object { $shadowsBefore -notcontains $_ })
            $vanished = @($shadowsBefore | Where-Object { $shadowsAfter -notcontains $_ })
            $cleaned = @(Remove-DrillShadowCopy -Marker $marker -Before $shadowsBefore)
            $log = Get-Content -LiteralPath (Join-Path $drill 'simple-profile-backup.log') -Raw -Encoding UTF8
            $report.ShadowCopies = [ordered]@{
                Before = $shadowsBefore.Count; LeftBehind = $leftBehind; RemovedByDrill = $cleaned; PreexistingRemoved = $vanished
            }
            $report.Snapshot = [ordered]@{ Created = $log.Contains('VSS snapshot created.'); Deleted = $log.Contains('VSS snapshot deleted.') }
            if (!$report.Snapshot.Created -or !$report.Snapshot.Deleted) { $failures.Add('The backup log does not show a created and deleted VSS snapshot.') }
            if ($leftBehind.Count) { $failures.Add("The backup left shadow copies behind: $($leftBehind -join ', ')") }
            if ($vanished.Count) { $failures.Add("Shadow copies that existed before the drill disappeared: $($vanished -join ', ')") }
        }
        else {
            $lock.Dispose(); $lock = $null
            Write-Step 'Direct backup after releasing the lock (no snapshot)'
            Invoke-DrillBackup -Script $backupCopy -Environment @{ TEMP = $tempDir; TMP = $tempDir } -Parameters @{
                SourceDirectory = $profileDir; Destination = $archiveDir; Keep = 1; Exclude = @('*.tmp'); NoPopup = $true
            }
        }

        $archives = @(Get-ChildItem -LiteralPath $archiveDir -Filter 'Profile_*.zip' -File)
        if ($archives.Count -ne 1) { throw 'Expected one archive. Another profile backup may be running.' }
        $archive = $archives[0].FullName
        & $sevenZip t $archive '-bso0' '-bsp0'
        if ($LASTEXITCODE) { $failures.Add("7-Zip test failed with exit code $LASTEXITCODE.") }
        $report.Archive = [ordered]@{ Name = $archives[0].Name; Bytes = $archives[0].Length; Sha256 = (Get-FileSha256 $archive) }

        Write-Step 'Restoring into a new empty folder'
        if (Test-Path -LiteralPath $restoreDir) { throw 'The restore folder already exists.' }
        & $sevenZip x $archive "-o$restoreDir" '-bso0' '-bsp0'
        if ($LASTEXITCODE) { throw "7-Zip extraction failed with exit code $LASTEXITCODE." }

        Write-Step 'Comparing paths, sizes and SHA-256 digests'
        $source = @(Get-DrillManifest -Root $profileDir)
        $restored = @(Get-DrillManifest -Root $restoreDir)
        $excluded = @($fixture | Where-Object { $_.Exclude -eq 'Always' -or ($useVss -and $_.Exclude -eq 'Profile') } | ForEach-Object { $_.Path })
        $expected = @($source | Where-Object { $excluded -cnotcontains $_.Path })
        foreach ($entry in $fixture) {
            $onDisk = @($source | Where-Object { $_.Path -ceq $entry.Path })
            if ($onDisk.Count -ne 1 -or $onDisk[0].Sha256 -ne $entry.Sha256) { $failures.Add("Fixture file changed before comparison: $($entry.Path)") }
        }
        $difference = Compare-DrillManifest -Expected $expected -Actual $restored
        $excludedPresent = @($restored | Where-Object { $excluded -ccontains $_.Path } | ForEach-Object { $_.Path })
        $hidden = @($restored | Where-Object { $_.Path -ceq 'Documents\hidden-readonly.txt' })
        $dated = @($restored | Where-Object { $_.Path -ceq 'Documents\old-timestamp.txt' })
        $report.Restore = [ordered]@{
            Files = $restored.Count; Bytes = ($restored | Measure-Object Bytes -Sum).Sum
            Missing = $difference.Missing; Extra = $difference.Extra; Changed = $difference.Changed; ExcludedPresent = $excludedPresent
            EmptyFolderRestored = [IO.Directory]::Exists((Get-LongPath "$restoreDir\Desktop\Empty folder"))
            HiddenReadOnlyKept = ($hidden.Count -eq 1 -and ($hidden[0].Attributes -band 3) -eq 3)
            TimestampKept = ($dated.Count -eq 1 -and [math]::Abs(($dated[0].LastWriteTimeUtc - (New-Object DateTime 2001, 2, 3, 4, 5, 6, ([DateTimeKind]::Utc))).TotalSeconds) -le 2)
        }
        $restoredByPath = @{}
        foreach ($item in $restored) { $restoredByPath[$item.Path] = $item.Sha256 }
        $report.Files = @($expected | ForEach-Object {
            [ordered]@{ Path = $_.Path; Bytes = $_.Bytes; SourceSha256 = $_.Sha256; RestoredSha256 = $restoredByPath[$_.Path] }
        })
        foreach ($name in 'Missing', 'Extra', 'Changed', 'ExcludedPresent') {
            if (@($report.Restore[$name]).Count) { $failures.Add("$name files: $(@($report.Restore[$name]) -join ', ')") }
        }
        if (!$report.Restore.EmptyFolderRestored) { $failures.Add('The empty folder was not restored.') }
        if (!$report.Restore.HiddenReadOnlyKept) { $failures.Add('Hidden and read-only attributes were not restored.') }
        if (!$report.Restore.TimestampKept) { $failures.Add('The 2001 timestamp was not restored.') }
    }
    catch {
        $failures.Add("Drill stopped: $($_.Exception.Message)")
    }
    finally {
        if ($lock) { $lock.Dispose() }
        if ($useVss) {
            try {
                $late = @(Remove-DrillShadowCopy -Marker $marker -Before $shadowsBefore)
                if ($late.Count) { $failures.Add("Removed shadow copies left by an interrupted backup: $($late -join ', ')") }
            }
            catch { $failures.Add("Could not check for leftover shadow copies: $($_.Exception.Message)") }
        }
        $report.Failures = @($failures)
        if ($failures.Count -eq 0) { $report.Result = 'Passed' }
        $report.CompletedUtc = [DateTime]::UtcNow.ToString('o')
        $report.DurationSeconds = [math]::Round(([DateTime]::UtcNow - $started).TotalSeconds, 1)
        $report.KeptFiles = [bool]$KeepFiles
        [IO.File]::WriteAllText($ReportPath, ($report | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
        if ($KeepFiles) { Write-Step "Files kept in $drill" } else { Remove-DrillDirectory $drill }
    }

    if ($report.Result -eq 'Passed') {
        $what = if ($useVss) { 'from a VSS snapshot while one file was locked' } else { 'without VSS (harness check)' }
        Write-Step ("PASSED: {0} files, {1:N0} bytes restored byte-for-byte {2}." -f $report.Restore.Files, $report.Restore.Bytes, $what)
        Write-Step "Archive $($report.Archive.Name) SHA-256 $($report.Archive.Sha256)"
    }
    else {
        foreach ($failure in $failures) { Write-Step "FAILED: $failure" }
    }
    Write-Step "Report: $ReportPath"
    if ($report.Result -ne 'Passed') { throw 'The restore drill failed. See the report.' }
}

function Test-VssDrillReport {
    param([Parameter(Mandatory)][string]$Path)
    $report = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $problems = @()
    if ($report.Tool -ne 'Test-VssRestoreDrill') { return [pscustomobject]@{ Verified = $false; Problems = @('Not a drill report.'); Files = @() } }
    if ($report.Result -ne 'Passed') { $problems += "Result is $($report.Result)." }
    $problems += @($report.Failures | Where-Object { $_ })
    if ($report.Mode -ne 'Vss') { $problems += 'The drill ran without VSS (-SkipVss).' }
    else {
        if (!$report.Snapshot.Created -or !$report.Snapshot.Deleted) { $problems += 'No created and deleted snapshot in the log.' }
        if (@($report.ShadowCopies.LeftBehind | Where-Object { $_ }).Count -or @($report.ShadowCopies.PreexistingRemoved | Where-Object { $_ }).Count) {
            $problems += 'Shadow copies changed.'
        }
    }
    if (!$report.Control.BlockedByLockedFile) { $problems += 'The locked file did not block the direct backup.' }
    foreach ($name in 'Missing', 'Extra', 'Changed', 'ExcludedPresent') {
        if (@($report.Restore.$name | Where-Object { $_ }).Count) { $problems += "$name files reported." }
    }
    if (!$report.Restore.EmptyFolderRestored) { $problems += 'The empty folder was not restored.' }
    if (!$report.Restore.HiddenReadOnlyKept) { $problems += 'Hidden and read-only attributes were not restored.' }
    if (!$report.Restore.TimestampKept) { $problems += 'The 2001 timestamp was not restored.' }
    $files = @($report.Files)
    if ($files.Count -lt 8) { $problems += "Only $($files.Count) files compared." }
    foreach ($file in $files) {
        if (!$file.SourceSha256 -or $file.SourceSha256 -ne $file.RestoredSha256) { $problems += "Digest mismatch: $($file.Path)" }
    }
    if (!@($files | Where-Object { $_.Path -ceq $report.Fixture.LockedFile -and $_.RestoredSha256 }).Count) { $problems += 'The locked file was not restored.' }
    [pscustomobject]@{ Verified = ($problems.Count -eq 0); Problems = $problems; Mode = $report.Mode; Archive = $report.Archive; Files = $files }
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($PSCmdlet.ParameterSetName -eq 'Verify') {
        $result = Test-VssDrillReport -Path $VerifyReport
        Write-Host ('{0,8}  {1,-19}  {2,-7}  {3}' -f 'Bytes', 'SHA-256', 'Digest', 'Restored file')
        foreach ($file in $result.Files) {
            $digest = ([string]$file.RestoredSha256).PadRight(16).Substring(0, 16) + '...'
            $match = if ($file.SourceSha256 -and $file.SourceSha256 -eq $file.RestoredSha256) { 'match' } else { 'DIFFERS' }
            $shown = [string]$file.Path
            # Keep the deep path readable: first folder, file name and the full length.
            if ($shown.Length -gt 60) { $shown = '{0}\...\{1} ({2} characters)' -f $shown.Split('\')[0], $shown.Split('\')[-1], $shown.Length }
            Write-Host ('{0,8}  {1}  {2,-7}  {3}' -f $file.Bytes, $digest, $match, $shown)
        }
        if (!$result.Verified) {
            $result.Problems | ForEach-Object { Write-Host "Problem: $_" }
            throw 'The drill report did not verify.'
        }
        Write-Host "Verified: $($result.Mode) drill, $($result.Files.Count) files match, archive SHA-256 $($result.Archive.Sha256)."
    }
    else {
        Invoke-VssRestoreDrill -Scratch $Scratch -ReportPath $ReportPath -SkipVss:$SkipVss -KeepFiles:$KeepFiles
    }
}
