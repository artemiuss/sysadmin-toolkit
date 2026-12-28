Describe 'Maintenance safety' {
    It 'rejects compaction without explicit apply' {
        $path = Join-Path (Split-Path $PSScriptRoot) 'wsl\Invoke-WslMaintenance.ps1'
        { & $path -Compact } | Should -Throw '*-Apply*'
    }
    It 'rejects a source directory without a dedicated target' {
        $path = Join-Path (Split-Path $PSScriptRoot) 'backup\windows-profile-backup\simple-profile-backup.ps1'
        { & $path -SourceDirectory $PSScriptRoot -WhatIf } | Should -Throw '*dedicated destination*'
    }
}
