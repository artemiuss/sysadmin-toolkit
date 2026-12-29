#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Destination,
    [ValidateRange(1,365)][int]$Keep = 3,
    [switch]$Encrypt,
    [string]$SourceDirectory,
    [string[]]$Exclude = @(),
    [switch]$NoPopup
)

$ErrorActionPreference = 'Stop'

$logFile = Join-Path $PSScriptRoot 'simple-profile-backup.log'

function Write-Log {
    param([string]$Message)

    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message
    $utf8WithoutBom = New-Object Text.UTF8Encoding($false)
    [IO.File]::AppendAllText($logFile, $line + [Environment]::NewLine, $utf8WithoutBom)
    Write-Host $line
}

function Get-WmiReturnCode {
    param($Result)

    if ($null -eq $Result) {
        return 0
    }

    $returnValueProperty = $Result.PSObject.Properties['ReturnValue']
    if ($returnValueProperty) {
        return [int]$returnValueProperty.Value
    }

    if ($Result -is [ValueType]) {
        return [int]$Result
    }

    return 0
}

$mutex = New-Object Threading.Mutex($false, "SimpleProfileBackup-$env:USERNAME")
$hasMutex = $false
$localArchive = $null
$partial = $null
$shadow = $null
$sevenZipProcess = $null
$sevenZipStarted = $false
$shadowMarker = Join-Path $env:TEMP 'SimpleProfileBackup.shadow-id'

try {
    try {
        $hasMutex = $mutex.WaitOne(0)
    }
    catch [Threading.AbandonedMutexException] {
        $hasMutex = $true
    }

    if (-not $hasMutex) {
        Write-Log 'Skipped: another backup is already running.'
        return
    }

    $isAdministrator = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )

    $source = $env:USERPROFILE
    if ($SourceDirectory) {
        if (!$Destination) { throw 'Specify a dedicated destination for a directory backup.' }
        $item = Get-Item -LiteralPath $SourceDirectory
        if (!$item.PSIsContainer) { throw 'Expected a source directory.' }
        $source = $item.FullName.TrimEnd('\')
        if ($source.Length -lt 3) { throw 'Select a directory below the drive root.' }
    }
    foreach ($pattern in $Exclude) {
        if (!$pattern -or $pattern -match '["\r\n]') { throw 'Invalid exclusion.' }
    }
    if (!$SourceDirectory -and $PSVersionTable.PSEdition -eq 'Core') {
        # PowerShell 7 proxies Get-WmiObject through Windows PowerShell. The copies it returns cannot delete a snapshot.
        throw 'Run VSS backups in Windows PowerShell 5.1 (powershell.exe).'
    }
    if ($SourceDirectory -and ($env:TEMP -eq $source -or $env:TEMP.StartsWith("$source\", [StringComparison]::OrdinalIgnoreCase))) {
        throw 'Choose a source that does not contain the temporary archive directory.'
    }
    $oneDrive = $env:OneDrive
    $useOneDrive = -not $Destination
    if ($useOneDrive) {
        if (-not $oneDrive -or -not (Test-Path -LiteralPath $oneDrive -PathType Container)) {
            throw 'Specify -Destination or sign in to OneDrive.'
        }
        $Destination = Join-Path $oneDrive 'Backup'
    }
    $backupFolder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination).TrimEnd('\')
    if ($backupFolder.Length -lt 3 -or $backupFolder -eq $source -or
        (!$useOneDrive -and $backupFolder.StartsWith("$source\", [StringComparison]::OrdinalIgnoreCase))) {
        throw 'Choose a dedicated backup folder outside the profile or use the OneDrive default.'
    }
    $sevenZip = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
    if (-not (Test-Path -LiteralPath $sevenZip)) { throw 'Install 7-Zip in Program Files.' }
    if (-not $PSCmdlet.ShouldProcess($backupFolder, "Back up $source and keep $Keep archives")) { return }
    if (!$SourceDirectory) {
        if (-not $isAdministrator) { throw 'Run Windows PowerShell as administrator.' }

        # Remove all VSS snapshots previously tracked by this script.
        if (Test-Path $shadowMarker) {
            if (-not $isAdministrator) {
                throw 'Administrator rights are required to remove stale VSS snapshots.'
            }

            $staleShadowIds = @(
                Get-Content $shadowMarker -ErrorAction SilentlyContinue |
                    ForEach-Object { $_.Trim() } |
                    Where-Object { $_ -match '^\{[0-9a-f-]{36}\}$' } |
                    Select-Object -Unique
            )
            $failedShadowIds = @()

            foreach ($staleShadowId in $staleShadowIds) {
                $staleShadow = Get-WmiObject Win32_ShadowCopy -Filter "ID='$staleShadowId'" -ErrorAction SilentlyContinue
                if ($staleShadow) {
                    $deleteResult = $staleShadow.Delete()
                    $deleteCode = Get-WmiReturnCode $deleteResult
                    if ($deleteCode -eq 0) {
                        Write-Log "Removed stale VSS snapshot: $staleShadowId"
                    }
                    else {
                        $failedShadowIds += $staleShadowId
                        Write-Log "WARNING: Failed to remove stale VSS snapshot $staleShadowId; code=$deleteCode."
                    }
                }
            }

            if ($failedShadowIds.Count -gt 0) {
                [IO.File]::WriteAllLines($shadowMarker, [string[]]$failedShadowIds)
                throw 'One or more stale VSS snapshots could not be removed.'
            }

            Remove-Item $shadowMarker -Force -ErrorAction SilentlyContinue
        }
    }

    $extension = if ($Encrypt) { '7z' } else { 'zip' }
    $archiveName = 'Profile_{0:yyyy-MM-dd_HH-mm-ss}.{1}' -f (Get-Date), $extension
    $finalArchive = Join-Path $backupFolder $archiveName
    $localArchive = Join-Path $env:TEMP ("{0}.{1}" -f [guid]::NewGuid(), $extension)
    if (Test-Path -LiteralPath $finalArchive) { throw 'Archive already exists.' }

    New-Item -ItemType Directory -Path $backupFolder -Force | Out-Null
    Write-Log "Starting: $finalArchive"

    if ($SourceDirectory) {
        $snapshotSource = $source
        Write-Log 'Directory backup without VSS. Keep source files unchanged.'
    } else {
        Write-Log 'Creating VSS snapshot...'
        $sourceVolume = [IO.Path]::GetPathRoot($source)
        $shadowClass = [WmiClass]'root\cimv2:Win32_ShadowCopy'
        $shadowResult = $shadowClass.Create($sourceVolume, 'ClientAccessible')
        if ($shadowResult.ReturnValue -ne 0) {
            throw "Failed to create VSS snapshot; code=$($shadowResult.ReturnValue)."
        }

        [IO.File]::AppendAllText($shadowMarker, $shadowResult.ShadowID + [Environment]::NewLine)
        $shadow = Get-WmiObject Win32_ShadowCopy -Filter "ID='$($shadowResult.ShadowID)'"
        if (-not $shadow) {
            throw 'The VSS snapshot was created but could not be opened.'
        }

        $relativeSource = $source.Substring($sourceVolume.Length).TrimStart('\')
        $snapshotSource = $shadow.DeviceObject.TrimEnd('\') + '\' + $relativeSource
        Write-Log 'VSS snapshot created.'
    }

    $sevenZipArguments = @(
        'a'
        "-t$extension"
        $localArchive
        "$snapshotSource\*"
        '-mx=1'
        '-mmt=on'
        '-ssw'
        '-snl'
        '-bso0'
        '-bsp0'
        '-sccUTF-8'

        '-xr!AppData\Local\Temp\*'
        '-xr!AppData\Local\Microsoft\WindowsApps\*'
        '-xr!LOCK'
        '-xr!*.lock'
        '-xr!SingletonLock'
        '-xr!SingletonCookie'
        '-xr!SingletonSocket'
    )

    foreach ($pattern in $Exclude) { $sevenZipArguments += "-xr!$pattern" }
    if ($oneDrive -and !$SourceDirectory) {
        $sevenZipArguments += "-xr!$(Split-Path $oneDrive -Leaf)\*"
    }
    if ($Encrypt) {
        # 7-Zip prompts on the console. Keep the password out of the command line.
        $sevenZipArguments = @($sevenZipArguments | Where-Object { $_ -ne '-bso0' })
        $sevenZipArguments += '-mhe=on', '-p'
        & $sevenZip @sevenZipArguments
        $sevenZipExitCode = $LASTEXITCODE
        $sevenZipOutput = @()
    } else {
        $quotedArguments = @(
            foreach ($argument in $sevenZipArguments) {
                '"' + $argument.Replace('"', '\"') + '"'
            }
        )

        $processInfo = New-Object Diagnostics.ProcessStartInfo
        $processInfo.FileName = $sevenZip
        $processInfo.Arguments = $quotedArguments -join ' '
        $processInfo.UseShellExecute = $false
        $processInfo.CreateNoWindow = $true
        $processInfo.RedirectStandardOutput = $true
        $processInfo.RedirectStandardError = $true
        $processInfo.StandardOutputEncoding = [Text.Encoding]::UTF8
        $processInfo.StandardErrorEncoding = [Text.Encoding]::UTF8

        $sevenZipProcess = New-Object Diagnostics.Process
        $sevenZipProcess.StartInfo = $processInfo

        Write-Log '7-Zip started. Scanning profile...'
        $sevenZipTimer = [Diagnostics.Stopwatch]::StartNew()
        if (-not $sevenZipProcess.Start()) {
            throw 'Failed to start 7-Zip.'
        }
        $sevenZipStarted = $true

        $standardOutputTask = $sevenZipProcess.StandardOutput.ReadToEndAsync()
        $standardErrorTask = $sevenZipProcess.StandardError.ReadToEndAsync()

        while (-not $sevenZipProcess.WaitForExit(30000)) {
            $elapsed = $sevenZipTimer.Elapsed.ToString('hh\:mm\:ss')
            if (Test-Path $localArchive -PathType Leaf) {
                $currentSizeMB = [Math]::Round((Get-Item $localArchive).Length / 1MB, 1)
                Write-Log "Progress: elapsed=$elapsed; archive=${currentSizeMB} MB"
            }
            else {
                Write-Log "Progress: elapsed=$elapsed; scanning profile..."
            }
        }

        $sevenZipProcess.WaitForExit()
        $sevenZipTimer.Stop()
        $sevenZipExitCode = $sevenZipProcess.ExitCode
        $standardOutput = $standardOutputTask.Result
        $standardError = $standardErrorTask.Result
        $sevenZipOutput = @(
            ($standardOutput + [Environment]::NewLine + $standardError) -split '\r?\n'
        )
        $sevenZipElapsed = $sevenZipTimer.Elapsed.ToString('hh\:mm\:ss')
        Write-Log "7-Zip finished: elapsed=$sevenZipElapsed; exit=$sevenZipExitCode"

    }
    $archiveExists = Test-Path $localArchive -PathType Leaf
    if ($sevenZipExitCode -ne 0 -or -not $archiveExists -or (Get-Item $localArchive).Length -eq 0) {
        for ($i = 0; $i -lt $sevenZipOutput.Count; $i++) {
            $text = ([string]$sevenZipOutput[$i]).Replace([char]0, [char]32).Trim()
            if ($text -match '^(ERROR:|System ERROR:)') {
                Write-Log "7-Zip: $text"
                if ($i + 1 -lt $sevenZipOutput.Count) {
                    $detail = ([string]$sevenZipOutput[$i + 1]).Replace([char]0, [char]32).Trim()
                    if ($detail) {
                        Write-Log "7-Zip: $detail"
                    }
                }
            }
        }
        Remove-Item $localArchive -Force -ErrorAction SilentlyContinue
        throw "7-Zip failed with exit code $sevenZipExitCode."
    }

    Write-Log 'Checking archive integrity...'
    if ($Encrypt) { & $sevenZip t $localArchive '-bsp0' }
    else { & $sevenZip t $localArchive '-bso0' '-bsp0' }
    if ($LASTEXITCODE -ne 0) { throw 'Local archive integrity check failed.' }
    # Verify the transferred bytes before rotating previous backups.
    $digest = (Get-FileHash -LiteralPath $localArchive -Algorithm SHA256).Hash
    $partial = Join-Path $backupFolder ("{0}.partial" -f [guid]::NewGuid())
    Copy-Item -LiteralPath $localArchive -Destination $partial -ErrorAction Stop
    if ((Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash -ne $digest) {
        throw 'Destination archive verification failed. Previous backups retained.'
    }
    Move-Item -LiteralPath $partial -Destination $finalArchive
    $partial = $null
    $archives = @(
        Get-ChildItem -LiteralPath $backupFolder -Filter "Profile_*.$extension" -File |
            Where-Object { $_.Name -match '^Profile_\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d\.(zip|7z)$' } |
            Sort-Object Name -Descending
    )
    if ($archives.Count -gt $Keep) {
        $archives | Select-Object -Skip $Keep | ForEach-Object {
            if ($_.FullName -ne $finalArchive) {
                Write-Log "Removing old archive: $($_.Name)"
                Remove-Item -LiteralPath $_.FullName -Force
            }
        }
    }
    if ($useOneDrive) { & attrib.exe +U -P $finalArchive }

    $archiveSizeMB = [Math]::Round((Get-Item -LiteralPath $finalArchive).Length / 1MB, 1)
    Write-Log "Completed: $archiveName; size=${archiveSizeMB} MB; exit=$sevenZipExitCode"
}
catch {
    $originalError = $_
    $errorMessage = $originalError.Exception.Message
    if ($WhatIfPreference) { throw $originalError }
    try { Write-Log "ERROR: $errorMessage" } catch { Write-Warning "Cannot write the log: $($_.Exception.Message)" }

    # Show a notification only when the backup fails. Unattended runs rely on the log and exit code.
    if (!$NoPopup) {
        try {
            $popup = New-Object -ComObject WScript.Shell
            $notification = "Profile backup failed.`r`n`r`n$errorMessage`r`n`r`nCheck simple-profile-backup.log"
            $null = $popup.Popup($notification, 120, 'Profile backup failed', 16)
        }
        catch {
            Write-Log "WARNING: Windows notification failed: $($_.Exception.Message)"
        }
    }

    # An uncaught error makes PowerShell return exit code 1 to Task Scheduler.
    throw $originalError
}
finally {
    $shadowDeleted = $false
    if ($sevenZipProcess -and $sevenZipStarted) {
        if (-not $sevenZipProcess.HasExited) {
            Stop-Process -Id $sevenZipProcess.Id -Force -ErrorAction SilentlyContinue
        }
        $sevenZipProcess.Dispose()
    }
    if ($shadow) {
        try {
            $deleteResult = $shadow.Delete()
            $deleteCode = Get-WmiReturnCode $deleteResult
            if ($deleteCode -ne 0) {
                Write-Log "WARNING: Failed to delete VSS snapshot; code=$deleteCode."
            }
            else {
                $shadowDeleted = $true
                Write-Log 'VSS snapshot deleted.'
            }
        }
        catch {
            Write-Log "WARNING: Failed to delete VSS snapshot: $($_.Exception.Message)"
        }
    }
    if ($shadowDeleted) {
        Remove-Item $shadowMarker -Force -ErrorAction SilentlyContinue
    }
    if ($localArchive -and (Test-Path $localArchive)) {
        Remove-Item $localArchive -Force -ErrorAction SilentlyContinue
    }
    if ($partial) { Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue }
    if ($hasMutex) {
        $mutex.ReleaseMutex()
    }
    $mutex.Dispose()
}
