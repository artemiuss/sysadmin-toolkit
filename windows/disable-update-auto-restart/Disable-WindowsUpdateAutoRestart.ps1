#Requires -Version 5.1

<#
Prevents scheduled Windows Update auto-restarts while a user is signed in.
Requires AUOptions=4 (automatic download and scheduled installation).
Does not cancel a pending or user-scheduled restart, or override managed deadlines.
Run with -Restore to restore the three original policy values.
#>
[CmdletBinding()]
param([switch]$Restore, [switch]$Status)

$ErrorActionPreference = 'Stop'
$registryPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
$backupPath = Join-Path $PSScriptRoot 'WindowsUpdate-RestartPolicy.backup.json'
$policies = [ordered]@{
    NoAutoUpdate = 0
    AUOptions = 4
    NoAutoRebootWithLoggedOnUsers = 1
}

if ($Status) {
    $current = Get-ItemProperty -LiteralPath $registryPath -ErrorAction SilentlyContinue
    foreach ($key in $policies.Keys) {
        [pscustomobject]@{ Policy=$key; Current=$current.$key; Proposed=$policies[$key] }
    }
    return
}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run elevated to change Windows Update policy.'
}

function Read-Backup {
    $saved = Get-Content -LiteralPath $backupPath -Raw | ConvertFrom-Json
    if ($saved.Version -ne 1 -or
        $saved.ComputerName -ne $env:COMPUTERNAME -or
        $saved.RegistryPath -ne $registryPath -or
        @($saved.Values).Count -ne $policies.Count) {
        throw 'The backup does not match this computer or script.'
    }
    foreach ($policyName in $policies.Keys) {
        if (@($saved.Values | Where-Object { $_.Name -eq $policyName }).Count -ne 1) {
            throw "Invalid backup entry: $policyName"
        }
    }
    return $saved
}

if ($Restore) {
    if (-not (Test-Path -LiteralPath $backupPath)) {
        throw "Backup not found: $backupPath"
    }
    $backup = Read-Backup
    foreach ($entry in $backup.Values) {
        if ($entry.Exists) {
            if (-not (Test-Path -LiteralPath $registryPath)) {
                New-Item -Path $registryPath -Force | Out-Null
            }
            $restoredValue = switch ($entry.Kind) {
                'DWord' { [int]$entry.Value; break }
                'QWord' { [long]$entry.Value; break }
                'Binary' { ,([byte[]]$entry.Value); break }
                'None' { ,([byte[]]$entry.Value); break }
                'MultiString' { ,([string[]]$entry.Value); break }
                'String' { [string]$entry.Value; break }
                'ExpandString' { [string]$entry.Value; break }
                default { throw "Unsupported registry type: $($entry.Kind)" }
            }
            New-ItemProperty -Path $registryPath -Name $entry.Name -Value $restoredValue -PropertyType $entry.Kind -Force | Out-Null
        } elseif (Test-Path -LiteralPath $registryPath) {
            $existingKey = Get-Item -LiteralPath $registryPath
            try {
                if ($existingKey.GetValueNames() -contains $entry.Name) {
                    Remove-ItemProperty -LiteralPath $registryPath -Name $entry.Name
                }
            } finally {
                $existingKey.Dispose()
            }
        }
    }
    Write-Host 'Original policy values restored. The backup was kept.'
} else {
    if (Test-Path -LiteralPath $backupPath) {
        $null = Read-Backup
        Write-Host "Keeping the original backup: $backupPath"
    } else {
        $originalValues = @()
        $originalKey = $null
        try {
            if (Test-Path -LiteralPath $registryPath) {
                $originalKey = Get-Item -LiteralPath $registryPath
            }
            foreach ($policyName in $policies.Keys) {
                $exists = $null -ne $originalKey -and $originalKey.GetValueNames() -contains $policyName
                $originalKind = $null
                $originalValue = $null
                if ($exists) {
                    $originalKind = $originalKey.GetValueKind($policyName).ToString()
                    $originalValue = $originalKey.GetValue($policyName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                }
                $originalValues += [pscustomobject]@{
                    Name = $policyName
                    Exists = $exists
                    Kind = $originalKind
                    Value = $originalValue
                }
            }
        } finally {
            if ($null -ne $originalKey) { $originalKey.Dispose() }
        }
        [pscustomobject]@{
            Version = 1
            ComputerName = $env:COMPUTERNAME
            RegistryPath = $registryPath
            CreatedUtc = [DateTime]::UtcNow.ToString('o')
            Values = $originalValues
        } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $backupPath -Encoding UTF8
        Write-Host "Backup saved: $backupPath"
    }

    if (-not (Test-Path -LiteralPath $registryPath)) {
        New-Item -Path $registryPath -Force | Out-Null
    }
    foreach ($policyName in $policies.Keys) {
        New-ItemProperty -Path $registryPath -Name $policyName -Value $policies[$policyName] -PropertyType DWord -Force | Out-Null
    }
}

Write-Host 'Refreshing computer policy (up to 60 seconds)...'
& "$env:SystemRoot\System32\gpupdate.exe" /target:computer /wait:60
if ($LASTEXITCODE -ne 0) {
    Write-Warning 'Policy refresh did not finish successfully. Registry changes were saved.'
}

if (-not $Restore) {
    $applied = Get-ItemProperty -LiteralPath $registryPath
    foreach ($policyName in $policies.Keys) {
        if ($applied.$policyName -ne $policies[$policyName]) {
            throw "Policy was overridden: $policyName. Check organization management settings."
        }
    }
    Write-Host 'Applied: automatic update restarts are restricted while a user is signed in.'
    Write-Host 'No restart was requested. To undo, run this script with -Restore.'
}
