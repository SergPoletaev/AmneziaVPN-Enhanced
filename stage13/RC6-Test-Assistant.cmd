@echo off
setlocal
powershell.exe -NoProfile -STA -File "%~dp0RC6-Test-Assistant.ps1"
if errorlevel 1 pause
