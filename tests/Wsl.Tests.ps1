# WSL maintenance and compaction with stubbed native programs. Nothing here can stop WSL.

BeforeAll {
    $repository = Split-Path $PSScriptRoot
    $maintenance = Join-Path $repository 'wsl\Invoke-WslMaintenance.ps1'
    $compact = Join-Path $repository 'wsl\compact-vhdx\Compact-WslDisk.ps1'
    . (Join-Path $repository 'Start-Toolkit.ps1')
    # A test that reaches these stubs without a mock fails instead of touching the real WSL.
    function wsl.exe { throw 'Unexpected wsl.exe call' }
    function diskpart.exe { throw 'Unexpected diskpart.exe call' }
    # The compaction tests call this before each run. If either name resolved to the real program,
    # a missing or broken mock would shut down WSL on a developer PC, so refuse to go on.
    function Assert-NativeStubbed {
        foreach ($name in 'wsl.exe', 'diskpart.exe') {
            $command = Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1
            if (!$command -or $command.CommandType -notin 'Alias', 'Function') {
                throw "Refusing to run: $name resolves to $($command.CommandType) $($command.Source), not to a mock or stub."
            }
        }
    }

    function Get-FunctionText([string]$Path, [string]$Name) {
        $tokens = $null
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
        $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $Name }, $true).Extent.Text
    }

    function New-FakeProcess([int]$Id, [string]$Name, [int]$Parent, [int]$Minute) {
        [pscustomobject]@{ ProcessId = $Id; Name = $Name; ParentProcessId = $Parent; CreationDate = (Get-Date '2026-01-01').AddMinutes($Minute) }
    }
}

Describe 'WSL launch detection' {
    BeforeEach {
        $script:savedInterop = $env:WSL_INTEROP
        $script:savedDistro = $env:WSL_DISTRO_NAME
        $env:WSL_INTEROP = $null
        $env:WSL_DISTRO_NAME = $null
        Mock Get-CimInstance { $script:processes[[int]($Filter -replace '\D', '')] } -ParameterFilter { $ClassName -eq 'Win32_Process' }
    }
    AfterEach {
        $env:WSL_INTEROP = $script:savedInterop
        $env:WSL_DISTRO_NAME = $script:savedDistro
    }

    It 'is the same function in every script' {
        $reference = Get-FunctionText (Join-Path $repository 'Start-Toolkit.ps1') 'Test-LaunchedFromWsl'
        $reference | Should -Not -BeNullOrEmpty
        Get-FunctionText $maintenance 'Test-LaunchedFromWsl' | Should -Be $reference
        Get-FunctionText $compact 'Test-LaunchedFromWsl' | Should -Be $reference
    }

    It 'finds wsl.exe among the parent processes' {
        $script:processes = @{ $PID = New-FakeProcess $PID 'powershell.exe' 200 10; 200 = New-FakeProcess 200 'wsl.exe' 300 5 }
        Test-LaunchedFromWsl | Should -BeTrue
    }

    It 'accepts a Windows terminal' {
        $script:processes = @{
            $PID = New-FakeProcess $PID 'powershell.exe' 300 10
            300 = New-FakeProcess 300 'WindowsTerminal.exe' 400 5
            400 = New-FakeProcess 400 'explorer.exe' 4 1
        }
        Test-LaunchedFromWsl | Should -BeFalse
    }

    It 'ignores a parent ID that a newer process reused' {
        $script:processes = @{ $PID = New-FakeProcess $PID 'powershell.exe' 200 10; 200 = New-FakeProcess 200 'wsl.exe' 300 20 }
        Test-LaunchedFromWsl | Should -BeFalse
    }

    It 'trusts WSL variables when Windows receives them' {
        $script:processes = @{}
        $env:WSL_DISTRO_NAME = 'Fixture'
        Test-LaunchedFromWsl | Should -BeTrue
    }
}

Describe 'Compaction from a WSL shell' {
    BeforeEach {
        $script:savedDistro = $env:WSL_DISTRO_NAME
        $env:WSL_DISTRO_NAME = 'Fixture'
    }
    AfterEach { $env:WSL_DISTRO_NAME = $script:savedDistro }

    It 'stops the maintenance command before any WSL call' {
        { & $maintenance -Distro Fixture -Apply -Compact -Confirm:$false } | Should -Throw '*separate Windows terminal*'
    }

    It 'stops a direct compaction before the registry lookup' {
        { & $compact -Distro Fixture -Confirm:$false } | Should -Throw '*outside WSL*'
    }

    It 'still allows a preview' {
        $message = try { & $compact -Distro Fixture -WhatIf; '' } catch { $_.Exception.Message }
        $message | Should -Not -BeLike '*outside WSL*'
    }
}

Describe 'Maintenance preview' {
    BeforeEach {
        # The mock runs inside the called script, so record calls in a global list.
        $global:ToolkitWslCalls = New-Object 'System.Collections.Generic.List[string]'
        Mock wsl.exe {
            $global:LASTEXITCODE = 0
            $line = $args -join ' '
            $global:ToolkitWslCalls.Add($line)
            switch -Wildcard ($line) {
                '*wslpath*' { '/mnt/c/fixture/ubuntu-clean.sh' }
                '*df -B1*' { 'Used'; '4294967296' }
                '*--list*' { 'Fixture' }
                '*ubuntu-clean.sh*' { 'Preview complete. No files were removed.' }
                default { 'PID COMMAND' }
            }
        }
    }
    AfterEach { Remove-Variable -Name ToolkitWslCalls -Scope Global -ErrorAction SilentlyContinue }

    It 'estimates reclaimable space without cleaning' {
        # Registry and disk lookups for Compact-WslDisk.ps1 -Status, limited to this test.
        function Get-ChildItem { [pscustomobject]@{ DistributionName = 'Fixture'; Version = 2; BasePath = 'C:\fixture' } }
        function Get-ItemProperty { process { $_ } }
        function Get-Item { [pscustomobject]@{ Name = 'ext4.vhdx'; FullName = 'C:\fixture\ext4.vhdx'; PSIsContainer = $false; Length = 10GB } }
        $output = (& $maintenance -Distro Fixture 6>&1 | ForEach-Object { "$_" }) -join "`n"
        $output | Should -BeLike '*ext4.vhdx is 10*0 GiB on Windows, 4*0 GiB is in use inside Fixture. Compaction could return up to about 6*0 GiB*'
        @($global:ToolkitWslCalls | Where-Object { $_ -like '*--apply*' }).Count | Should -Be 0
        @($global:ToolkitWslCalls | Where-Object { $_ -like '*--dry-run --caches*' }).Count | Should -Be 1
    }

    It 'keeps going when the estimate is unavailable' {
        function Get-ChildItem { }
        $output = (& $maintenance -Distro Fixture 3>&1 6>&1 | ForEach-Object { "$_" }) -join "`n"
        $output | Should -BeLike '*Compaction estimate unavailable*'
        $output | Should -BeLike '*Processes in Fixture*'
    }
}

Describe 'Compaction run' {
    BeforeAll {
        # Registry and disk lookups for one WSL2 distro. Dot-source inside each test.
        $fakeDisk = {
            function Get-ChildItem { [pscustomobject]@{ DistributionName = 'Fixture'; Version = 2; BasePath = 'C:\fixture' } }
            function Get-ItemProperty { process { $_ } }
            function Get-Item {
                $disk = [pscustomobject]@{ Name = 'ext4.vhdx'; FullName = 'C:\fixture\ext4.vhdx'; PSIsContainer = $false; Length = 10GB }
                $disk | Add-Member -MemberType ScriptMethod -Name Refresh -Value { $this.Length = 7GB }
                $disk
            }
        }
    }
    BeforeEach {
        $script:savedInterop = $env:WSL_INTEROP
        $script:savedDistro = $env:WSL_DISTRO_NAME
        $env:WSL_INTEROP = $null
        $env:WSL_DISTRO_NAME = $null
        Mock Get-CimInstance {} -ParameterFilter { $ClassName -eq 'Win32_Process' }
        Mock Test-ToolkitAdministrator { $true }
        Mock Write-Host {}
        Mock wsl.exe {
            $global:LASTEXITCODE = 0
            switch -Wildcard ($args -join ' ') {
                '*wslpath*' { '/mnt/c/fixture/ubuntu-clean.sh' }
                '*--apply*' { $global:LASTEXITCODE = 1 }
                default { 'Fixture' }
            }
        }
        Mock diskpart.exe { $global:LASTEXITCODE = 0; 'DiskPart successfully compacted the virtual disk file.' }
        # These tests run the real shutdown path. Fail before it unless both programs are mocked.
        Assert-NativeStubbed
    }
    AfterEach {
        $env:WSL_INTEROP = $script:savedInterop
        $env:WSL_DISTRO_NAME = $script:savedDistro
    }

    It 'uses the same elevation check in every script' {
        $reference = Get-FunctionText (Join-Path $repository 'Start-Toolkit.ps1') 'Test-ToolkitAdministrator'
        $reference | Should -Not -BeNullOrEmpty
        Get-FunctionText $maintenance 'Test-ToolkitAdministrator' | Should -Be $reference
        Get-FunctionText $compact 'Test-ToolkitAdministrator' | Should -Be $reference
    }

    It 'shows DiskPart output and returns only the result' {
        . $fakeDisk
        $result = & $compact -Distro Fixture -Confirm:$false
        @($result).Count | Should -Be 1
        $result.ReclaimedBytes | Should -Be 3GB
        Should -Invoke wsl.exe -Times 1 -Exactly -ParameterFilter { $args -contains '--shutdown' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -like '*successfully compacted*' }
    }

    It 'shows the DiskPart error before it fails' {
        . $fakeDisk
        Mock diskpart.exe { $global:LASTEXITCODE = 1; 'Virtual Disk Service error:'; 'The file is being used by another process.' }
        { & $compact -Distro Fixture -Confirm:$false } | Should -Throw '*DiskPart failed*'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -like '*being used by another process*' }
    }

    It 'checks elevation before the cleanup when compaction is requested' {
        . $fakeDisk
        Mock Test-ToolkitAdministrator { $false }
        { & $maintenance -Distro Fixture -Apply -Compact -Confirm:$false } | Should -Throw '*Administrator*'
        Should -Invoke wsl.exe -Times 0 -Exactly
        Should -Invoke diskpart.exe -Times 0 -Exactly
    }

    It 'previews compaction without elevation' {
        . $fakeDisk
        Mock Test-ToolkitAdministrator { $false }
        { & $maintenance -Distro Fixture -Apply -Compact -WhatIf 3>$null } | Should -Not -Throw
        Should -Invoke wsl.exe -Times 1 -Exactly -ParameterFilter { $args -contains '--dry-run' }
        Should -Invoke wsl.exe -Times 0 -Exactly -ParameterFilter { $args -contains '--apply' -or $args -contains '--shutdown' }
        Should -Invoke diskpart.exe -Times 0 -Exactly
    }
}
