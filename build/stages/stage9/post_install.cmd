@echo off
setlocal
rem Create only after both service queries explicitly report absence.
set "ENHANCED_SERVICE_EXE=%~dp0AmneziaVPN-service.exe"
set "ENHANCED_OWNER_FILE=%~dp0.enhanced-service-owner"
powershell.exe -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; $p=$env:ENHANCED_SERVICE_EXE; $f=$env:ENHANCED_OWNER_FILE; if (!(Test-Path -LiteralPath $p -PathType Leaf) -or (Test-Path -LiteralPath $f)) {exit 11}; foreach ($name in @('AmneziaVPN-service','AmneziaWGTunnel$AmneziaVPN')) { & sc.exe query $name | Out-Null; if ($LASTEXITCODE -ne 1060) {exit 12} }; try { $token=[Guid]::NewGuid().ToString('N'); New-Service -Name 'AmneziaVPN-service' -BinaryPathName ('{0}{1}{0}' -f [char]34,$p) -StartupType Automatic -DependsOn 'BFE','nsi' -ErrorAction Stop | Out-Null; $key='HKLM:\SYSTEM\CurrentControlSet\Services\AmneziaVPN-service'; New-ItemProperty -LiteralPath $key -Name 'EnhancedInstallOwner' -PropertyType String -Value $token -ErrorAction Stop | Out-Null; New-Item -ItemType File -Path $f -Value $token -ErrorAction Stop | Out-Null } catch { Write-Error $_; exit 13 }; exit 0"
exit /b %errorlevel%
