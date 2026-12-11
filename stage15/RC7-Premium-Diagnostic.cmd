@echo off
setlocal
rem Process-scoped execution policy only; does not change Windows policy settings.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0RC7-Premium-Diagnostic.ps1"
set "rc=%errorlevel%"
if not "%rc%"=="0" pause
exit /b %rc%
