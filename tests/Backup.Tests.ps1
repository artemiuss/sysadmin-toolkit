# Profile backup behavior and the restore drill harness. Only disposable data under TestDrive.

BeforeAll {
    $repository = Split-Path $PSScriptRoot
    $folder = Join-Path $repository 'backup\windows-profile-backup'
    . (Join-Path $folder 'Test-VssRestoreDrill.ps1')
    $sevenZip = Join-Path $env:ProgramFiles '7-Zip\7z.exe'

    function New-Entry([string]$Path, [string]$Sha256) {
        [pscustomobject]@{ Path = $Path; Bytes = 1; Sha256 = $Sha256 }
    }

    function New-PassingReport {
        $files = @(
            'AppData\Local\Mail\mailbox.pst', 'Documents\a.txt', 'Documents\b.txt', 'Documents\c.txt',
            'Documents\d.txt', 'Documents\e.txt', 'Documents\f.txt', 'Pictures\photo.bin'
        ) | ForEach-Object { [ordered]@{ Path = $_; Bytes = 1; SourceSha256 = 'AB'; RestoredSha256 = 'AB' } }
        [ordered]@{
            Tool = 'Test-VssRestoreDrill'; Mode = 'Vss'; Result = 'Passed'; Failures = @()
            Fixture = @{ LockedFile = 'AppData\Local\Mail\mailbox.pst' }
            Control = @{ BlockedByLockedFile = $true }
            Snapshot = @{ Created = $true; Deleted = $true }
            ShadowCopies = @{ LeftBehind = @(); PreexistingRemoved = @() }
            Restore = @{
                Missing = @(); Extra = @(); Changed = @(); ExcludedPresent = @()
                EmptyFolderRestored = $true; HiddenReadOnlyKept = $true; TimestampKept = $true
            }
            Archive = @{ Sha256 = 'CD' }
            Files = @($files)
        }
    }

    function Save-Report($Report) {
        $path = Join-Path $TestDrive ('report-{0}.json' -f [guid]::NewGuid())
        [IO.File]::WriteAllText($path, ($Report | ConvertTo-Json -Depth 6))
        return $path
    }
}

Describe 'Profile backup script' {
    BeforeEach {
        Copy-Item (Join-Path $folder 'simple-profile-backup.ps1') $TestDrive -Force
        $script:backup = Join-Path $TestDrive 'simple-profile-backup.ps1'
        $script:log = Join-Path $TestDrive 'simple-profile-backup.log'
        Remove-Item -LiteralPath $script:log -ErrorAction SilentlyContinue
    }

    It 'writes no log during a preview' {
        { & $script:backup -SourceDirectory (Join-Path $TestDrive 'missing') -Destination (Join-Path $TestDrive 'out') -WhatIf } | Should -Throw
        Test-Path -LiteralPath $script:log | Should -BeFalse
    }

    It 'logs errors when popups are disabled' {
        { & $script:backup -SourceDirectory (Join-Path $TestDrive 'missing') -Destination (Join-Path $TestDrive 'out') -NoPopup 6>$null } | Should -Throw
        Get-Content -LiteralPath $script:log -Raw | Should -Match 'ERROR: '
    }

    It 'refuses VSS mode in PowerShell 7' -Skip:($PSVersionTable.PSEdition -ne 'Core') {
        { & $script:backup -Destination (Join-Path $TestDrive 'out') -WhatIf } | Should -Throw '*Windows PowerShell 5.1*'
    }

    It 'rejects invalid exclusions' {
        { & $script:backup -SourceDirectory $TestDrive -Destination 'C:\Backups\Test' -Exclude 'bad"pattern' -WhatIf } | Should -Throw '*Invalid exclusion*'
    }
}

Describe 'Drill manifest comparison' {
    It 'reports missing, extra and changed files' {
        $expected = @((New-Entry 'a.txt' 'AA'), (New-Entry 'b.txt' 'BB'), (New-Entry 'C.txt' 'CC'))
        $actual = @((New-Entry 'a.txt' 'AA'), (New-Entry 'b.txt' 'XX'), (New-Entry 'c.txt' 'CC'), (New-Entry 'd.txt' 'DD'))
        $result = Compare-DrillManifest -Expected $expected -Actual $actual
        $result.Missing | Should -Be @('C.txt')
        $result.Changed | Should -Be @('b.txt')
        $result.Extra | Should -Be @('c.txt', 'd.txt')
    }

    It 'accepts identical manifests' {
        $entries = @((New-Entry 'a.txt' 'AA'), (New-Entry ('b-' + [char]0x03A9 + '.txt') 'BB'))
        $result = Compare-DrillManifest -Expected $entries -Actual $entries
        @($result.Missing).Count + @($result.Extra).Count + @($result.Changed).Count | Should -Be 0
    }

    It 'builds a fixture that matches its recorded digests' {
        $root = Join-Path $TestDrive 'fixture'
        try {
            $fixture = @(New-DrillFixture -Root $root)
            $manifest = @(Get-DrillManifest -Root $root)
            $manifest.Count | Should -Be $fixture.Count
            foreach ($entry in $fixture) {
                @($manifest | Where-Object { $_.Path -ceq $entry.Path })[0].Sha256 | Should -Be $entry.Sha256 -Because $entry.Path
            }
            @($fixture | Where-Object { $_.Locked }).Count | Should -Be 1
            ($fixture | ForEach-Object { "$root\$($_.Path)".Length } | Measure-Object -Maximum).Maximum | Should -BeGreaterThan 260
            [IO.Directory]::Exists((Get-LongPath "$root\Desktop\Empty folder")) | Should -BeTrue
        }
        finally { Remove-DrillDirectory $root }
    }
}

Describe 'Drill report verification' {
    It 'accepts a complete VSS report' {
        (Test-VssDrillReport -Path (Save-Report (New-PassingReport))).Verified | Should -BeTrue
    }

    It 'rejects a digest mismatch' {
        $report = New-PassingReport
        $report.Files[3].RestoredSha256 = 'FF'
        $result = Test-VssDrillReport -Path (Save-Report $report)
        $result.Verified | Should -BeFalse
        $result.Problems | Should -Contain 'Digest mismatch: Documents\c.txt'
    }

    It 'rejects a report without a snapshot or a working lock' {
        $report = New-PassingReport
        $report.Snapshot.Deleted = $false
        $report.Control.BlockedByLockedFile = $false
        $problems = (Test-VssDrillReport -Path (Save-Report $report)).Problems
        $problems | Should -Contain 'No created and deleted snapshot in the log.'
        $problems | Should -Contain 'The locked file did not block the direct backup.'
    }

    It 'rejects a report that lost attributes, the timestamp or the empty folder' {
        $report = New-PassingReport
        $report.Restore.HiddenReadOnlyKept = $false
        $report.Restore.TimestampKept = $false
        $report.Restore.EmptyFolderRestored = $false
        $result = Test-VssDrillReport -Path (Save-Report $report)
        $result.Verified | Should -BeFalse
        $result.Problems | Should -Contain 'Hidden and read-only attributes were not restored.'
        $result.Problems | Should -Contain 'The 2001 timestamp was not restored.'
        $result.Problems | Should -Contain 'The empty folder was not restored.'
    }

    It 'rejects a harness-only report' {
        $report = New-PassingReport
        $report.Mode = 'Direct'
        (Test-VssDrillReport -Path (Save-Report $report)).Problems | Should -Be @('The drill ran without VSS (-SkipVss).')
    }
}

Describe 'Restore drill' {
    It 'passes the harness check without VSS and removes its files' -Skip:(!(Test-Path -LiteralPath (Join-Path $env:ProgramFiles '7-Zip\7z.exe'))) {
        $report = Join-Path $TestDrive 'harness.json'
        Invoke-VssRestoreDrill -Scratch $TestDrive -ReportPath $report -SkipVss 6>$null
        $result = Test-VssDrillReport -Path $report
        $result.Problems | Should -Be @('The drill ran without VSS (-SkipVss).')
        $result.Files.Count | Should -Be 11
        @(Get-ChildItem -LiteralPath $TestDrive -Directory -Filter 'vss-drill-*').Count | Should -Be 0
    }

    It 'fails when attributes or the timestamp are lost' -Skip:(!(Test-Path -LiteralPath (Join-Path $env:ProgramFiles '7-Zip\7z.exe'))) {
        # Strip the attributes and the timestamp from the restored copy only.
        $realManifest = ${function:Get-DrillManifest}
        Mock Get-DrillManifest {
            & $realManifest -Root $Root | ForEach-Object {
                if ($Root -like '*\restored') { $_.Attributes = [IO.FileAttributes]::Normal; $_.LastWriteTimeUtc = [DateTime]::UtcNow }
                $_
            }
        }
        $report = Join-Path $TestDrive 'stripped.json'
        { Invoke-VssRestoreDrill -Scratch $TestDrive -ReportPath $report -SkipVss 6>$null } | Should -Throw '*drill failed*'
        $failures = @((Get-Content -LiteralPath $report -Raw | ConvertFrom-Json).Failures)
        $failures | Should -Contain 'Hidden and read-only attributes were not restored.'
        $failures | Should -Contain 'The 2001 timestamp was not restored.'
    }

    It 'requires elevation for a snapshot' -Skip:($PSVersionTable.PSEdition -eq 'Core' -or ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        { Invoke-VssRestoreDrill -Scratch $TestDrive -ReportPath (Join-Path $TestDrive 'never.json') 6>$null } | Should -Throw '*elevated*'
    }

    It 'refuses a snapshot in PowerShell 7' -Skip:($PSVersionTable.PSEdition -ne 'Core') {
        { Invoke-VssRestoreDrill -Scratch $TestDrive -ReportPath (Join-Path $TestDrive 'never.json') 6>$null } | Should -Throw '*Windows PowerShell 5.1*'
    }
}
