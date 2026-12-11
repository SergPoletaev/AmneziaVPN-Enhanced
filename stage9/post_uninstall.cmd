@echo off
setlocal
rem Undo may execute even after a failed DO. Never delete unowned services.
set "ENHANCED_SERVICE_EXE=%~dp0AmneziaVPN-service.exe"
powershell.exe -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; $p=$env:ENHANCED_SERVICE_EXE; $key='HKLM:\SYSTEM\CurrentControlSet\Services\AmneziaVPN-service'; $svc=Get-CimInstance Win32_Service | Where-Object Name -eq 'AmneziaVPN-service'; $owner=(Get-ItemProperty -LiteralPath $key -Name EnhancedInstallOwner -ErrorAction SilentlyContinue).EnhancedInstallOwner; if (!$svc -or $owner -ne $p -or $svc.PathName.Trim([char]34) -ne $p) { Write-Host 'No owned service; skipping rollback'; exit 0 }; if (Get-Service -Name 'AmneziaWGTunnel$AmneziaVPN' -ErrorAction SilentlyContinue) { Write-Error 'Tunnel service still exists: disconnect before removal'; exit 21 }; try { if ($svc.State -ne 'Stopped') { Stop-Service -Name 'AmneziaVPN-service' -ErrorAction Stop; (Get-Service -Name 'AmneziaVPN-service').WaitForStatus('Stopped',[TimeSpan]::FromSeconds(30)) }; & sc.exe delete 'AmneziaVPN-service'; exit $LASTEXITCODE } catch { Write-Error $_; exit 22 }"
exit /b %errorlevel%
