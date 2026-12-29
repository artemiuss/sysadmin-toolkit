@echo off
rem Opens the toolkit menu in Windows PowerShell 5.1. Keep this file beside Start-Toolkit.ps1.
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Start-Toolkit.ps1" %*
