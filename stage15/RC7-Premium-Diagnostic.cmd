@echo off
setlocal
powershell.exe -NoProfile -STA -File "%~dp0RC7-Premium-Diagnostic.ps1"
if errorlevel 1 pause
