@echo off
powershell.exe -NoLogo -NoProfile -STA -File "%~dp0compose.ps1"
if errorlevel 1 pause
