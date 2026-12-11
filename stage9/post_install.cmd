@echo off
setlocal
rem No cleanup of other installations. A failed create does not confer ownership.
set "ENHANCED_SERVICE_EXE=%~dp0AmneziaVPN-service.exe"
powershell.exe -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; $p=$env:ENHANCED_SERVICE_EXE; if (!(Test-Path -LiteralPath $p -PathType Leaf)) {exit 11}; if (Get-Service -Name 'AmneziaVPN-service','AmneziaWGTunnel$AmneziaVPN' -ErrorAction SilentlyContinue) {exit 12}; try { New-Service -Name 'AmneziaVPN-service' -BinaryPathName ([char]34+$p+[char]34) -StartupType Automatic -DependsOn 'BFE','nsi' -ErrorAction Stop | Out-Null; New-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\AmneziaVPN-service' -Name 'EnhancedInstallOwner' -PropertyType String -Value $p -Force -ErrorAction Stop | Out-Null } catch { Write-Error $_; exit 13 }; exit 0"
exit /b %errorlevel%
