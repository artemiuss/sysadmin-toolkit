# Static checks that keep every script loadable in Windows PowerShell 5.1.

BeforeDiscovery {
    $repository = Split-Path $PSScriptRoot
    $scripts = @(Get-ChildItem -LiteralPath $repository -Recurse -File -Filter '*.ps1' |
        Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' } |
        ForEach-Object { @{ Name = $_.FullName.Substring($repository.Length + 1); Path = $_.FullName } })
    $documents = @(Get-ChildItem -LiteralPath $repository -Recurse -File -Filter '*.md' |
        Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' } |
        ForEach-Object { @{ Name = $_.FullName.Substring($repository.Length + 1); Path = $_.FullName } })
    $batchFiles = @(Get-ChildItem -LiteralPath $repository -Recurse -File -Filter '*.cmd' |
        Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' } |
        ForEach-Object { @{ Name = $_.FullName.Substring($repository.Length + 1); Path = $_.FullName } })
    # Release archives leave out .github.
    $hasWorkflow = Test-Path -LiteralPath (Join-Path $repository '.github\workflows\checks.yml')
}

Describe 'PowerShell script <Name>' -ForEach $scripts {
    It 'is ASCII, because Windows PowerShell 5.1 reads files without a BOM as ANSI' {
        $bytes = [IO.File]::ReadAllBytes($Path)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }

    It 'parses without errors' {
        $tokens = $null
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
    }

    It 'checks the Administrators group through the enum' {
        # With a string, IsInRole resolves 'Administrator' to the built-in account instead of the group.
        Get-Content -LiteralPath $Path -Raw | Should -Not -Match "IsInRole\(\s*['""]"
    }
}

Describe 'Document <Name>' -ForEach $documents {
    It 'links only to files that exist' {
        $text = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        foreach ($match in [regex]::Matches($text, '\]\(([^)#\s]+)(#[^)]*)?\)')) {
            $target = $match.Groups[1].Value
            if ($target -match '^[a-z]+:') { continue }
            Test-Path -LiteralPath (Join-Path (Split-Path $Path) $target) | Should -BeTrue -Because "$Name links to $target"
        }
    }
}

Describe 'Batch file <Name>' -ForEach $batchFiles {
    It 'uses CRLF line endings, because cmd.exe can miss goto labels in LF files' {
        $text = [IO.File]::ReadAllText($Path)
        $text | Should -Match "`r`n"
        $text.Replace("`r`n", '') | Should -Not -Match "[`r`n]"
    }
}

Describe 'CI workflow' -Skip:(!$hasWorkflow) {
    It 'keeps the VSS drill report as an artifact, also when the drill fails' {
        $workflow = Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot) '.github\workflows\checks.yml') -Raw
        $job = $workflow.Substring($workflow.IndexOf('  vss-drill:'))
        $job = $job.Substring(0, $job.IndexOf("`n  linux:"))
        $job | Should -Match '(?s)if: always\(\)\s+uses: actions/upload-artifact@v\d+'
        $job | Should -Match 'path: \$\{\{ runner\.temp \}\}[\\/]vss-drill\.json'
    }
}
