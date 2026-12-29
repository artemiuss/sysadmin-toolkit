# Interactive menu and dependency check. Every tool invocation is mocked.

BeforeAll {
    $repository = Split-Path $PSScriptRoot
    . (Join-Path $repository 'Start-Toolkit.ps1')
    # Stubs make native programs mockable and fail loudly if a test reaches them.
    function wsl.exe { throw 'wsl.exe must be mocked' }

    function Set-MenuInput([string[]]$Values) {
        $script:menuInput = New-Object 'System.Collections.Generic.Queue[string]'
        foreach ($value in $Values) { $script:menuInput.Enqueue($value) }
    }
}

Describe 'Tool table' {
    It 'resolves every script in the repository layout' {
        foreach ($tool in Get-ToolkitTool) {
            if ($tool.Script) { Resolve-ToolkitPath $tool.Script | Should -Not -BeNullOrEmpty -Because $tool.Key }
        }
    }

    It 'resolves scripts copied into a flat folder' {
        $saved = $script:ToolkitRoot
        try {
            Copy-Item (Join-Path $repository 'wsl\compact-vhdx\Compact-WslDisk.ps1') $TestDrive
            $script:ToolkitRoot = $TestDrive
            Resolve-ToolkitPath 'wsl\compact-vhdx\Compact-WslDisk.ps1' | Should -Be (Join-Path $TestDrive 'Compact-WslDisk.ps1')
            Resolve-ToolkitPath 'wsl\Invoke-WslMaintenance.ps1' | Should -BeNullOrEmpty
        }
        finally { $script:ToolkitRoot = $saved }
    }

    It 'uses unique keys' {
        $keys = @(Get-ToolkitTool | ForEach-Object { $_.Key })
        @($keys | Select-Object -Unique).Count | Should -Be $keys.Count
    }

    It 'rejects an unknown key' {
        { Invoke-ToolkitTool -Key 'format-disk' } | Should -Throw '*Unknown tool*'
    }
}

Describe 'Menu loop' {
    BeforeEach {
        Mock Invoke-ToolkitScript { [pscustomobject]@{ Distro = 'Fixture'; Disk = 'ext4.vhdx'; FileBytes = 1; FileGiB = 0; Method = 'DiskPart' } }
        Mock Read-Host { if ($script:menuInput.Count) { $script:menuInput.Dequeue() } else { 'q' } }
        Mock Write-Host {}
        Mock Test-LaunchedFromWsl { $false }
    }

    It 'quits without running a tool' {
        Set-MenuInput 'q'
        Show-ToolkitMenu
        Should -Invoke Invoke-ToolkitScript -Times 0 -Exactly
    }

    It 'ignores choices outside the list' {
        Set-MenuInput 'abc', '0', '13', '-1', 'Q'
        Show-ToolkitMenu
        Should -Invoke Invoke-ToolkitScript -Times 0 -Exactly
    }

    It 'runs the selected preview once and returns to the menu' {
        Set-MenuInput '3', '', 'quit'
        Show-ToolkitMenu
        Should -Invoke Invoke-ToolkitScript -Times 1 -Exactly -ParameterFilter { $Path -like '*Compact-WslDisk.ps1' -and $Parameters.Status }
    }

    It 'keeps running after a tool fails' {
        Mock Invoke-ToolkitScript { throw 'boom' }
        Set-MenuInput '3', '', '3', '', 'q'
        { Show-ToolkitMenu } | Should -Not -Throw
        Should -Invoke Invoke-ToolkitScript -Times 2 -Exactly
    }
}

Describe 'Previews only' {
    BeforeEach {
        $script:calls = New-Object 'System.Collections.Generic.List[object]'
        Mock Invoke-ToolkitScript { $script:calls.Add([pscustomobject]@{ Path = $Path; Parameters = $Parameters }) }
        Mock Read-Host {
            switch -Wildcard ($Prompt) {
                'Dedicated folder*' { 'D:\Backups\Profile' }
                'Folder to back up*' { 'D:\Data' }
                'Dedicated destination*' { 'E:\Backups\Data' }
                'Local folder*' { 'D:\Documents' }
                'Remote*' { 'OneDrive:Backups/Documents' }
                default { '' }
            }
        }
        Mock Write-Host {}
        Mock Get-ToolkitDependency { [pscustomobject]@{ Check = 'Fixture'; Status = 'OK'; Detail = ''; NeededBy = '' } }
        Mock Test-LaunchedFromWsl { $false }
        Mock ConvertTo-ToolkitWslPath { '/mnt/c/fixture/' + (Split-Path $Path -Leaf) }
        Mock wsl.exe { $global:LASTEXITCODE = 0 }
        Mock Test-ToolkitAdministrator { $false }
    }

    It 'passes a preview switch for <_>' -ForEach @(
        'wsl-clean', 'wsl-disk', 'profile-backup', 'folder-backup', 'restore-test',
        'vss-drill', 'update-policy', 'disks', 'dlna', 'rclone') {
        Invoke-ToolkitTool -Key $_
        # An empty call list would pass the loop below without checking anything.
        $script:calls.Count | Should -Be 1
        foreach ($call in $script:calls) {
            $parameters = $call.Parameters
            $selfTest = $call.Path -like '*Test-ProfileRestore.ps1'
            $maintenancePreview = $call.Path -like '*Invoke-WslMaintenance.ps1' -and !$parameters.Apply -and !$parameters.Compact
            ($parameters.WhatIf -or $parameters.Status -or $parameters.List -or $parameters.SkipVss -or $selfTest -or $maintenancePreview) |
                Should -BeTrue -Because "$($call.Path) must run as a preview"
        }
    }

    It 'only reads the dependency state for deps' {
        Invoke-ToolkitTool -Key 'deps'
        Should -Invoke Get-ToolkitDependency -Times 1 -Exactly
        $script:calls.Count | Should -Be 0
        Should -Invoke wsl.exe -Times 0 -Exactly
    }

    It 'previews robocopy jobs inside WSL' {
        Invoke-ToolkitTool -Key 'robocopy'
        Should -Invoke wsl.exe -Times 1 -Exactly
        Should -Invoke wsl.exe -Times 1 -Exactly -ParameterFilter { $args -contains '--preview' }
        $script:calls.Count | Should -Be 0
    }

    It 'keeps the restore drill snapshot-free even when elevated' {
        Mock Test-ToolkitAdministrator { $true }
        Invoke-ToolkitTool -Key 'vss-drill'
        $script:calls.Count | Should -Be 1
        $script:calls[0].Parameters.SkipVss | Should -BeTrue
    }

    It 'leaves the OneDrive default to the backup script' {
        # An explicit -Destination inside the profile is rejected, and OneDrive lives in the profile.
        $savedOneDrive = $env:OneDrive
        try {
            $env:OneDrive = $TestDrive
            Mock Read-Host { '' } -ParameterFilter { $Prompt -like 'Dedicated folder*' }
            Invoke-ToolkitTool -Key 'profile-backup'
            $script:calls.Count | Should -Be 1
            $script:calls[0].Parameters.ContainsKey('Destination') | Should -BeFalse
            $script:calls[0].Parameters.WhatIf | Should -BeTrue
            Should -Invoke Write-Host -ParameterFilter { "$Object" -like '*simple-profile-backup.ps1 *elevated*' }
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { "$Object" -like '*-Destination*' }
        }
        finally { $env:OneDrive = $savedOneDrive }
    }

    It 'passes a profile backup folder that the user typed' {
        Invoke-ToolkitTool -Key 'profile-backup'
        $script:calls[0].Parameters.Destination | Should -Be 'D:\Backups\Profile'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -like '*simple-profile-backup.ps1 -Destination D:\Backups\Profile*' }
    }

    It 'removes the harness report of a passing restore drill' {
        Mock Invoke-ToolkitScript {
            $script:calls.Add([pscustomobject]@{ Path = $Path; Parameters = $Parameters })
            if ($Parameters.ReportPath) { Set-Content -LiteralPath $Parameters.ReportPath -Value '{}' }
        }
        Invoke-ToolkitTool -Key 'vss-drill'
        $report = $script:calls[0].Parameters.ReportPath
        $report | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $report | Should -BeFalse
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -like '*removed the passing harness report*' }
    }

    It 'says so when the harness report cannot be removed' {
        Mock Invoke-ToolkitScript {
            $script:calls.Add([pscustomobject]@{ Path = $Path; Parameters = $Parameters })
            Set-Content -LiteralPath $Parameters.ReportPath -Value '{}'
        }
        Mock Remove-Item {} -ParameterFilter { $LiteralPath -like '*vss-drill-harness-*' }
        Invoke-ToolkitTool -Key 'vss-drill'
        $report = $script:calls[0].Parameters.ReportPath
        try {
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { "$Object" -like '*removed the passing harness report*' }
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -like '*Could not remove the passing harness report*' }
        }
        finally { [IO.File]::Delete($report) }
    }

    It 'keeps the report of a failed restore drill' {
        Mock Invoke-ToolkitScript {
            $script:calls.Add([pscustomobject]@{ Path = $Path; Parameters = $Parameters })
            Set-Content -LiteralPath $Parameters.ReportPath -Value '{}'
            throw 'The restore drill failed. See the report.'
        }
        { Invoke-ToolkitTool -Key 'vss-drill' } | Should -Throw '*See the report*'
        $report = $script:calls[0].Parameters.ReportPath
        try { Test-Path -LiteralPath $report | Should -BeTrue }
        finally { Remove-Item -LiteralPath $report -ErrorAction SilentlyContinue }
    }

    It 'prints the next step instead of running it' {
        Invoke-ToolkitTool -Key 'dlna'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -like '*Apply-DLNA-Subnet.ps1 -Network 192.168.1.0/24 -Profile Private*elevated*' }
    }
}

Describe 'Dependency check' {
    BeforeEach {
        Mock Test-LaunchedFromWsl { $false }
    }

    It 'returns only known statuses' {
        $checks = @(Get-ToolkitDependency)
        $checks.Count | Should -BeGreaterThan 10
        $checks | ForEach-Object { $_.Status | Should -BeIn 'OK', 'Warning', 'Missing', 'Optional' }
    }

    It 'warns about UNC temp paths without interrupting the dependency report' {
        $previous = $env:TMP
        try {
            $env:TMP = '\\example.invalid\fixture\temp'
            $check = Get-ToolkitDependency | Where-Object Check -eq 'Temp space'
            $check.Status | Should -Be 'Warning'
            $check.Detail | Should -BeLike '*Check free space manually*'
        }
        finally { $env:TMP = $previous }
    }

    It 'reports a missing 7-Zip' {
        Mock Test-Path { $false } -ParameterFilter { $LiteralPath -like '*7-Zip*' }
        (Get-ToolkitDependency | Where-Object Check -eq '7-Zip').Status | Should -Be 'Missing'
    }

    It 'warns when the session is not elevated' {
        Mock Test-ToolkitAdministrator { $false }
        (Get-ToolkitDependency | Where-Object Check -eq 'Administrator').Status | Should -Be 'Warning'
    }

    It 'handles a computer without WSL' {
        Mock Get-Command { $null } -ParameterFilter { $Name -contains 'wsl.exe' }
        $checks = @(Get-ToolkitDependency)
        ($checks | Where-Object Check -eq 'WSL').Status | Should -Be 'Missing'
        @($checks | Where-Object Check -like 'Distro*').Count | Should -Be 0
    }

    It 'reports a distro that is not registered' {
        Mock Get-Command { [pscustomobject]@{ Name = 'wsl.exe' } } -ParameterFilter { $Name -contains 'wsl.exe' }
        Mock Get-ToolkitWslDistribution {}
        (Get-ToolkitDependency -Distro Fixture | Where-Object Check -eq 'Distro Fixture').Status | Should -Be 'Missing'
    }

    It 'warns about a WSL1 distro' {
        Mock Get-Command { [pscustomobject]@{ Name = 'wsl.exe' } } -ParameterFilter { $Name -contains 'wsl.exe' }
        Mock Get-ToolkitWslDistribution { [pscustomobject]@{ Name = 'Fixture'; Version = 1; VhdxBytes = $null } }
        (Get-ToolkitDependency -Distro Fixture | Where-Object Check -eq 'Distro Fixture').Status | Should -Be 'Warning'
    }

    It 'shows the size of a WSL2 disk' {
        Mock Get-Command { [pscustomobject]@{ Name = 'wsl.exe' } } -ParameterFilter { $Name -contains 'wsl.exe' }
        Mock Get-ToolkitWslDistribution { [pscustomobject]@{ Name = 'Fixture'; Version = 2; VhdxBytes = 85401272320 } }
        $check = Get-ToolkitDependency -Distro Fixture | Where-Object Check -eq 'Distro Fixture'
        $check.Status | Should -Be 'OK'
        $check.Detail | Should -BeLike ('*{0:N1} GiB' -f 79.5)
    }

    It 'warns in a session started from WSL' {
        Mock Test-LaunchedFromWsl { $true }
        (Get-ToolkitDependency | Where-Object Check -eq 'Session').Status | Should -Be 'Warning'
    }
}

Describe 'Size format' {
    It 'formats <Bytes> as <Text>' -ForEach @(
        @{ Bytes = 0; Text = '0 B' }
        @{ Bytes = 1023; Text = '1,023 B' }
        @{ Bytes = 1536; Text = '1.5 KiB' }
        @{ Bytes = 85401272320; Text = '79.5 GiB' }) {
        # Sizes follow the session culture, so compare with invariant separators swapped in.
        $format = [Globalization.CultureInfo]::CurrentCulture.NumberFormat
        $expected = ($Text -replace ',', '<group>' -replace '\.', $format.NumberDecimalSeparator) -replace '<group>', $format.NumberGroupSeparator
        Format-ToolkitSize $Bytes | Should -Be $expected
    }
}
