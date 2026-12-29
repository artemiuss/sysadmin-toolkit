#Requires -Version 5.1
<#
.SYNOPSIS
Choose a toolkit utility, check its dependencies and run its preview.

.DESCRIPTION
Lists the utilities in this repository, or in a flat folder that holds the same file names, and
runs only read-only previews, status views and self-tests on disposable data. Each preview ends
with the command for the next step, so changes always start from a command you run yourself.

.EXAMPLE
.\Start-Toolkit.ps1
.\Start-Toolkit.ps1 -CheckDependencies
.\Start-Toolkit.ps1 -Tool wsl-disk -Distro Ubuntu
#>
[CmdletBinding(DefaultParameterSetName = 'Menu')]
param(
    [Parameter(ParameterSetName = 'List', Mandatory)][switch]$List,
    [Parameter(ParameterSetName = 'Tool', Mandatory)][string]$Tool,
    [Parameter(ParameterSetName = 'Check', Mandatory)][switch]$CheckDependencies,
    [ValidatePattern('^[\w][\w.-]*$')][string]$Distro = 'Ubuntu'
)
$ErrorActionPreference = 'Stop'
$script:ToolkitRoot = $PSScriptRoot
$script:ToolkitDistro = $Distro

function Get-ToolkitTool {
    @(
        [pscustomobject]@{ Key = 'deps'; Title = 'Check dependencies'; Script = $null }
        [pscustomobject]@{ Key = 'wsl-clean'; Title = 'Ubuntu cache cleanup preview and WSL disk estimate'; Script = 'wsl\Invoke-WslMaintenance.ps1' }
        [pscustomobject]@{ Key = 'wsl-disk'; Title = 'WSL virtual disk size'; Script = 'wsl\compact-vhdx\Compact-WslDisk.ps1' }
        [pscustomobject]@{ Key = 'profile-backup'; Title = 'Profile backup preview (VSS)'; Script = 'backup\windows-profile-backup\simple-profile-backup.ps1' }
        [pscustomobject]@{ Key = 'folder-backup'; Title = 'Folder backup preview'; Script = 'backup\windows-profile-backup\simple-profile-backup.ps1' }
        [pscustomobject]@{ Key = 'restore-test'; Title = 'Backup restore self-test with disposable files'; Script = 'backup\windows-profile-backup\Test-ProfileRestore.ps1' }
        [pscustomobject]@{ Key = 'vss-drill'; Title = 'Restore drill with disposable files (no snapshot)'; Script = 'backup\windows-profile-backup\Test-VssRestoreDrill.ps1' }
        [pscustomobject]@{ Key = 'update-policy'; Title = 'Windows Update restart policy status'; Script = 'windows\disable-update-auto-restart\Disable-WindowsUpdateAutoRestart.ps1' }
        [pscustomobject]@{ Key = 'disks'; Title = 'Disk online and offline state'; Script = 'windows\toggle-disk\toggle-hdd-by-uniqueid.ps1' }
        [pscustomobject]@{ Key = 'dlna'; Title = 'DLNA firewall rule preview'; Script = 'windows\dlna-firewall\Apply-DLNA-Subnet.ps1' }
        [pscustomobject]@{ Key = 'rclone'; Title = 'rclone sync plan (offline)'; Script = 'backup\rclone-examples\Preview-Sync.ps1' }
        [pscustomobject]@{ Key = 'robocopy'; Title = 'Robocopy job preview'; Script = 'backup\robocopy-runner\run_robocopy.sh' }
    )
}

# Accept the repository layout and a flat folder with the same file names.
function Resolve-ToolkitPath([string]$Relative) {
    if (!$Relative) { return $null }
    foreach ($candidate in (Join-Path $script:ToolkitRoot $Relative), (Join-Path $script:ToolkitRoot (Split-Path $Relative -Leaf))) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return $null
}

function Test-ToolkitAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# WSL does not pass WSL_INTEROP to Windows programs, so also look for wsl.exe among the parents.
function Test-LaunchedFromWsl {
    if ($env:WSL_INTEROP -or $env:WSL_DISTRO_NAME) { return $true }
    $process = Get-CimInstance Win32_Process -Filter "ProcessId=$PID" -ErrorAction SilentlyContinue
    for ($depth = 0; $process -and $depth -lt 12; $depth++) {
        if ($process.Name -in 'wsl.exe', 'wslhost.exe', 'wslrelay.exe') { return $true }
        $parentId = $process.ParentProcessId
        if (!$parentId -or $parentId -eq $process.ProcessId) { break }
        $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$parentId" -ErrorAction SilentlyContinue
        # A parent that started later reused the PID of an exited process.
        if (!$parent -or ($parent.CreationDate -and $process.CreationDate -and $parent.CreationDate -gt $process.CreationDate)) { break }
        $process = $parent
    }
    return $false
}

function Get-ToolkitWslDistribution {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (!(Test-Path -LiteralPath $key)) { return }
    Get-ChildItem -LiteralPath $key | Get-ItemProperty | ForEach-Object {
        $vhdx = Join-Path ([string]$_.BasePath) 'ext4.vhdx'
        $bytes = $null
        if ($_.BasePath -and (Test-Path -LiteralPath $vhdx -PathType Leaf)) { $bytes = (Get-Item -LiteralPath $vhdx).Length }
        [pscustomobject]@{ Name = $_.DistributionName; Version = $_.Version; VhdxBytes = $bytes }
    }
}

function Format-ToolkitSize([double]$Bytes) {
    $units = 'B', 'KiB', 'MiB', 'GiB', 'TiB'
    $index = 0
    while ($Bytes -ge 1024 -and $index -lt $units.Count - 1) { $Bytes /= 1024; $index++ }
    if ($index -eq 0) { return '{0:N0} {1}' -f $Bytes, $units[$index] }
    return '{0:N1} {1}' -f $Bytes, $units[$index]
}

function New-ToolkitCheck([string]$Check, [string]$Status, [string]$Detail, [string]$NeededBy) {
    [pscustomobject]@{ Check = $Check; Status = $Status; Detail = $Detail; NeededBy = $NeededBy }
}

# Status: OK, Warning (works with limits), Missing (a tool cannot run), Optional (an extra is absent).
function Get-ToolkitDependency {
    param([string]$Distro = $script:ToolkitDistro)
    $edition = $PSVersionTable.PSEdition
    $version = $PSVersionTable.PSVersion
    if ($edition -eq 'Core') {
        New-ToolkitCheck 'PowerShell' 'Warning' "PowerShell $version. VSS backups need Windows PowerShell 5.1" 'profile backup, VSS drill'
    } else {
        New-ToolkitCheck 'PowerShell' 'OK' "Windows PowerShell $version" 'all tools'
    }
    if (Test-ToolkitAdministrator) {
        New-ToolkitCheck 'Administrator' 'OK' 'Elevated session' 'changes'
    } else {
        New-ToolkitCheck 'Administrator' 'Warning' 'Not elevated. Previews work' 'VSS backup, compaction, disk, firewall'
    }
    $sevenZip = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
    if (Test-Path -LiteralPath $sevenZip -PathType Leaf) {
        New-ToolkitCheck '7-Zip' 'OK' ('Version ' + (Get-Item -LiteralPath $sevenZip).VersionInfo.ProductVersion) 'backups, restore tests'
    } else {
        New-ToolkitCheck '7-Zip' 'Missing' 'Install 7-Zip under Program Files' 'backups, restore tests'
    }
    if (Get-Command wsl.exe -CommandType Application -ErrorAction SilentlyContinue) {
        New-ToolkitCheck 'WSL' 'OK' 'wsl.exe found' 'cleanup, compaction, robocopy'
        $matching = @(Get-ToolkitWslDistribution | Where-Object { $_.Name -eq $Distro })
        if ($matching.Count -ne 1) {
            New-ToolkitCheck "Distro $Distro" 'Missing' 'Not registered for this user' 'cleanup, compaction'
        } elseif ($matching[0].Version -ne 2) {
            New-ToolkitCheck "Distro $Distro" 'Warning' 'WSL1. Compaction needs WSL2' 'compaction'
        } elseif ($null -eq $matching[0].VhdxBytes) {
            New-ToolkitCheck "Distro $Distro" 'Warning' 'WSL2, ext4.vhdx not found' 'compaction'
        } else {
            New-ToolkitCheck "Distro $Distro" 'OK' ('WSL2, ext4.vhdx ' + (Format-ToolkitSize $matching[0].VhdxBytes)) 'cleanup, compaction'
        }
    } else {
        New-ToolkitCheck 'WSL' 'Missing' 'wsl.exe not found' 'cleanup, compaction, robocopy'
    }
    if (Test-LaunchedFromWsl) {
        New-ToolkitCheck 'Session' 'Warning' 'Started from WSL. Compact from a Windows terminal' 'compaction'
    } else {
        New-ToolkitCheck 'Session' 'OK' 'Windows terminal' 'compaction'
    }
    $vss = Get-Service -Name VSS -ErrorAction SilentlyContinue
    if (!$vss) {
        New-ToolkitCheck 'VSS service' 'Missing' 'Volume Shadow Copy service not found' 'profile backup, VSS drill'
    } elseif ([string]$vss.StartType -eq 'Disabled') {
        New-ToolkitCheck 'VSS service' 'Missing' 'Volume Shadow Copy service is disabled' 'profile backup, VSS drill'
    } else {
        New-ToolkitCheck 'VSS service' 'OK' "Start type $($vss.StartType), now $($vss.Status)" 'profile backup, VSS drill'
    }
    foreach ($program in @(
            @{ Name = 'DiskPart'; File = 'diskpart.exe'; NeededBy = 'compaction (default)' }
            @{ Name = 'Robocopy'; File = 'robocopy.exe'; NeededBy = 'robocopy runner' })) {
        if (Get-Command $program.File -CommandType Application -ErrorAction SilentlyContinue) {
            New-ToolkitCheck $program.Name 'OK' "$($program.File) found" $program.NeededBy
        } else {
            New-ToolkitCheck $program.Name 'Missing' "$($program.File) not found" $program.NeededBy
        }
    }
    foreach ($command in @(
            @{ Name = 'Disk cmdlets'; Command = 'Get-Disk'; NeededBy = 'disk state' }
            @{ Name = 'Firewall cmdlets'; Command = 'Get-NetFirewallRule'; NeededBy = 'DLNA rules' })) {
        if (Get-Command $command.Command -ErrorAction SilentlyContinue) {
            New-ToolkitCheck $command.Name 'OK' "$($command.Command) available" $command.NeededBy
        } else {
            New-ToolkitCheck $command.Name 'Missing' "$($command.Command) not available" $command.NeededBy
        }
    }
    if (Get-Command Optimize-VHD -ErrorAction SilentlyContinue) {
        New-ToolkitCheck 'Optimize-VHD' 'OK' 'Hyper-V module available' 'compaction -Method OptimizeVhd'
    } else {
        New-ToolkitCheck 'Optimize-VHD' 'Optional' 'Hyper-V module missing. DiskPart works without it' 'compaction -Method OptimizeVhd'
    }
    if (Get-Command rclone -CommandType Application -ErrorAction SilentlyContinue) {
        New-ToolkitCheck 'rclone' 'OK' 'rclone found on PATH' 'cloud sync'
    } else {
        New-ToolkitCheck 'rclone' 'Optional' 'Not on PATH' 'cloud sync'
    }
    if ($env:OneDrive -and (Test-Path -LiteralPath $env:OneDrive -PathType Container)) {
        New-ToolkitCheck 'OneDrive' 'OK' 'Folder found. Default backup destination' 'profile backup'
    } else {
        New-ToolkitCheck 'OneDrive' 'Optional' 'Folder not found. Pass -Destination' 'profile backup'
    }
    try {
        $tempRoot = [IO.Path]::GetPathRoot([IO.Path]::GetTempPath())
        # DriveInfo on .NET Framework accepts drive letters but rejects UNC roots.
        if ($tempRoot -notmatch '^[A-Za-z]:\\$') {
            New-ToolkitCheck 'Temp space' 'Warning' 'Non-local temp path. Check free space manually' 'backup staging'
            return
        }
        $free = [IO.DriveInfo]::new($tempRoot).AvailableFreeSpace
        $status = if ($free -ge 10GB) { 'OK' } else { 'Warning' }
        New-ToolkitCheck 'Temp space' $status ('{0} free on {1}' -f (Format-ToolkitSize $free), $tempRoot.TrimEnd('\')) 'backup staging'
    }
    catch {
        New-ToolkitCheck 'Temp space' 'Warning' 'Cannot query temp drive. Check free space manually' 'backup staging'
    }
}

function Read-ToolkitValue([string]$Prompt, [string]$Default = '') {
    $label = if ($Default) { "$Prompt [$Default]" } else { $Prompt }
    $value = Read-Host $label
    if ([string]::IsNullOrWhiteSpace($value)) { return $Default }
    return $value.Trim().Trim('"')
}

function Format-ToolkitArgument([string]$Value) {
    if ($Value -match '^[\w.:\\/-]+$') { return $Value }
    return "'" + $Value.Replace("'", "''") + "'"
}

function Show-NextStep([string[]]$Lines) {
    Write-Host ''
    Write-Host 'Next step, after reviewing the output:' -ForegroundColor Cyan
    foreach ($line in $Lines) { Write-Host "  $line" }
}

function Invoke-ToolkitScript([string]$Path, [hashtable]$Parameters = @{}) {
    & $Path @Parameters
}

function ConvertTo-ToolkitWslPath([string]$Path) {
    $text = (& wsl.exe -d $script:ToolkitDistro --exec wslpath -a $Path | Out-String).Replace([string][char]0, '').Trim()
    if ($LASTEXITCODE -or !$text.StartsWith('/')) { throw "Cannot translate $Path for WSL." }
    return $text
}

function Invoke-ToolkitTool {
    param([Parameter(Mandatory)][string]$Key)
    $tool = @(Get-ToolkitTool | Where-Object { $_.Key -eq $Key })
    if ($tool.Count -ne 1) { throw "Unknown tool: $Key. Use -List to see the keys." }
    $path = Resolve-ToolkitPath $tool[0].Script
    if ($tool[0].Script -and !$path) { throw "Cannot find $($tool[0].Script) next to Start-Toolkit.ps1." }
    $shown = Format-ToolkitArgument $path
    $distro = $script:ToolkitDistro
    Write-Host ''
    Write-Host "== $($tool[0].Title)" -ForegroundColor Cyan
    switch ($Key) {
        'deps' {
            Get-ToolkitDependency -Distro $distro | Format-Table -AutoSize -Wrap | Out-String -Width 200 | ForEach-Object { Write-Host $_.Trim() }
        }
        'wsl-clean' {
            Invoke-ToolkitScript $path @{ Distro = $distro }
            Show-NextStep @(
                "& $shown -Distro $distro -Apply",
                "& $shown -Distro $distro -Apply -Compact   # elevated Windows terminal outside WSL; stops ALL distros")
        }
        'wsl-disk' {
            Invoke-ToolkitScript $path @{ Distro = $distro; Status = $true } | Format-List | Out-String -Width 200 | ForEach-Object { Write-Host $_.Trim() }
            Show-NextStep @(
                "& $shown -Distro $distro -WhatIf",
                "& $shown -Distro $distro   # elevated Windows terminal outside WSL; stops ALL distros")
        }
        'profile-backup' {
            $default = ''
            if ($env:OneDrive -and (Test-Path -LiteralPath $env:OneDrive -PathType Container)) { $default = Join-Path $env:OneDrive 'Backup' }
            $destination = Read-ToolkitValue 'Dedicated folder for profile archives' $default
            if (!$destination) { Write-Host 'A destination folder is required.' -ForegroundColor Yellow; return }
            # OneDrive lives inside the profile, so the script accepts it only as its own default.
            if ($default -and $destination.TrimEnd('\') -eq $default.TrimEnd('\')) {
                Invoke-ToolkitScript $path @{ WhatIf = $true }
                Show-NextStep @("& $shown   # elevated Windows PowerShell 5.1, archives go to $(Format-ToolkitArgument $default)")
                return
            }
            Invoke-ToolkitScript $path @{ Destination = $destination; WhatIf = $true }
            Show-NextStep @("& $shown -Destination $(Format-ToolkitArgument $destination)   # elevated Windows PowerShell 5.1")
        }
        'folder-backup' {
            $source = Read-ToolkitValue 'Folder to back up'
            $destination = Read-ToolkitValue 'Dedicated destination folder'
            if (!$source -or !$destination) { Write-Host 'Both folders are required.' -ForegroundColor Yellow; return }
            Invoke-ToolkitScript $path @{ SourceDirectory = $source; Destination = $destination; WhatIf = $true }
            Show-NextStep @("& $shown -SourceDirectory $(Format-ToolkitArgument $source) -Destination $(Format-ToolkitArgument $destination)")
        }
        'restore-test' {
            Invoke-ToolkitScript $path @{}
        }
        'vss-drill' {
            # A real VSS run snapshots the whole volume. Keep it out of the preview menu.
            # A passing harness report never verifies, so do not leave one in the temp folder on every
            # run. Keep it after a failure, because the drill points to it.
            $report = Join-Path ([IO.Path]::GetTempPath()) ('vss-drill-harness-{0}.json' -f [guid]::NewGuid().ToString('N'))
            Invoke-ToolkitScript $path @{ SkipVss = $true; ReportPath = $report }
            Remove-Item -LiteralPath $report -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $report) {
                Write-Host "Could not remove the passing harness report $report." -ForegroundColor Yellow
            } else {
                Write-Host 'The menu removed the passing harness report. Run the drill directly to keep one.'
            }
            Show-NextStep @("& $shown   # full snapshot drill in elevated Windows PowerShell 5.1 on a disposable VM")
        }
        'update-policy' {
            Invoke-ToolkitScript $path @{ Status = $true } | Format-Table -AutoSize | Out-String -Width 200 | ForEach-Object { Write-Host $_.Trim() }
            $launcher = Format-ToolkitArgument ([IO.Path]::ChangeExtension($path, '.cmd'))
            Show-NextStep @("& $launcher   # asks for elevation and saves the current values", "& $launcher -Restore")
        }
        'disks' {
            Invoke-ToolkitScript $path @{ List = $true } | Format-Table -AutoSize | Out-String -Width 200 | ForEach-Object { Write-Host $_.Trim() }
            Show-NextStep @(
                'Get-Disk | Format-List Number,FriendlyName,UniqueId,IsBoot,IsSystem,IsOffline',
                "& $shown -action disable -uniqueId 'UNIQUE_ID' -WhatIf   # then elevated without -WhatIf")
        }
        'dlna' {
            $network = Read-ToolkitValue 'Source subnet' '192.168.1.0/24'
            $firewallProfile = Read-ToolkitValue 'Firewall profile (Private, Domain or Any)' 'Private'
            Invoke-ToolkitScript $path @{ Network = $network; Profile = $firewallProfile; WhatIf = $true }
            Show-NextStep @("& $shown -Network $network -Profile $firewallProfile   # elevated")
        }
        'rclone' {
            $source = Read-ToolkitValue 'Local folder'
            $remote = Read-ToolkitValue 'Remote and path, for example OneDrive:Backups/Documents'
            if (!$source -or !$remote) { Write-Host 'A folder and a remote are required.' -ForegroundColor Yellow; return }
            Invoke-ToolkitScript $path @{ Source = $source; Remote = $remote; WhatIf = $true } | Format-List | Out-String -Width 200 | ForEach-Object { Write-Host $_.Trim() }
            Show-NextStep @(
                "& $shown -Source $(Format-ToolkitArgument $source) -Remote $(Format-ToolkitArgument $remote)   # dry run, contacts the remote",
                "& $shown -Source $(Format-ToolkitArgument $source) -Remote $(Format-ToolkitArgument $remote) -Apply")
        }
        'robocopy' {
            $job = Read-ToolkitValue 'Job file' (Join-Path (Split-Path $path) 'example.cmd')
            if (!(Test-Path -LiteralPath $job -PathType Leaf)) { Write-Host 'Job file not found.' -ForegroundColor Yellow; return }
            $runner = ConvertTo-ToolkitWslPath $path
            $jobPath = ConvertTo-ToolkitWslPath $job
            & wsl.exe -d $distro --exec bash $runner --preview $jobPath
            if ($LASTEXITCODE) { throw 'The job preview failed.' }
            Show-NextStep @("wsl.exe -d $distro --exec bash $(Format-ToolkitArgument $runner) $(Format-ToolkitArgument $jobPath)   # runs the job")
        }
    }
}

function Get-ToolkitSessionLine {
    $parts = @("PowerShell $($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor) ($($PSVersionTable.PSEdition))")
    $parts += if (Test-ToolkitAdministrator) { 'elevated' } else { 'not elevated' }
    if (Test-LaunchedFromWsl) { $parts += 'started from WSL' }
    $parts += "distro $script:ToolkitDistro"
    return $parts -join ' | '
}

function Show-ToolkitMenu {
    $tools = @(Get-ToolkitTool)
    $session = Get-ToolkitSessionLine
    while ($true) {
        Write-Host ''
        Write-Host 'Sysadmin toolkit: previews and self-tests only' -ForegroundColor Cyan
        Write-Host $session
        Write-Host ''
        for ($index = 0; $index -lt $tools.Count; $index++) {
            $missing = $tools[$index].Script -and !(Resolve-ToolkitPath $tools[$index].Script)
            $suffix = if ($missing) { '  (not found)' } else { '' }
            Write-Host ('{0,3}  {1}{2}' -f ($index + 1), $tools[$index].Title, $suffix)
        }
        Write-Host '  Q  Quit'
        $choice = Read-Host 'Select'
        if ($null -eq $choice -or $choice -match '^\s*(q|quit|exit)\s*$') { return }
        $number = 0
        if (![int]::TryParse($choice.Trim(), [ref]$number) -or $number -lt 1 -or $number -gt $tools.Count) {
            Write-Host 'Enter a number from the list or Q.' -ForegroundColor Yellow
            continue
        }
        try { Invoke-ToolkitTool -Key $tools[$number - 1].Key }
        catch { Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red }
        $null = Read-Host 'Press Enter to return to the menu'
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    switch ($PSCmdlet.ParameterSetName) {
        'List' {
            $number = 0
            Get-ToolkitTool | ForEach-Object {
                $number++
                [pscustomobject]@{ Number = $number; Key = $_.Key; Title = $_.Title; Found = (!$_.Script -or [bool](Resolve-ToolkitPath $_.Script)) }
            }
        }
        'Check' { Invoke-ToolkitTool -Key deps }
        'Tool' { Invoke-ToolkitTool -Key $Tool }
        default { Show-ToolkitMenu }
    }
}
