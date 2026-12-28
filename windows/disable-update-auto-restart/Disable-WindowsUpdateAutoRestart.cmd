@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem Keep this launcher beside Disable-WindowsUpdateAutoRestart.ps1.
rem Optional argument: -Restore
set "WU_SCRIPT=%~dp0Disable-WindowsUpdateAutoRestart.ps1"
set "WU_RESTORE=0"

if not "%~2"=="" goto usage
if "%~1"=="" goto launch
if /i not "%~1"=="-Restore" goto usage
set "WU_RESTORE=1"

:launch
if not exist "%WU_SCRIPT%" goto missing
echo Starting Windows Update restart policy configuration...
echo Approve the administrator prompt if it appears.

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference = 'Stop'; try { $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent()); if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { if ($env:WU_RESTORE -eq '1') { & $env:WU_SCRIPT -Restore } else { & $env:WU_SCRIPT }; exit 0 }; $quote = [char]34; $argumentLine = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File ' + $quote + $env:WU_SCRIPT + $quote; if ($env:WU_RESTORE -eq '1') { $argumentLine += ' -Restore' }; $child = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -Verb RunAs -ArgumentList $argumentLine -Wait -PassThru; exit $child.ExitCode } catch { Write-Host ('Launcher error: ' + $_.Exception.Message) -ForegroundColor Red; exit 1 }"
set "WU_EXIT=%ERRORLEVEL%"
if "%WU_EXIT%"=="0" (
    echo Completed successfully.
) else (
    echo Failed or administrator access was declined. Exit code: %WU_EXIT%
    echo For error details, run this launcher from an administrator terminal.
)
pause
exit /b %WU_EXIT%

:missing
echo ERROR: PowerShell script not found:
echo "%WU_SCRIPT%"
echo Keep the CMD and PS1 files in the same folder.
pause
exit /b 2

:usage
echo Usage: "%~nx0" [-Restore]
pause
exit /b 2
