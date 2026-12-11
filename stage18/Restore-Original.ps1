$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
try {
    Write-Host 'Аварийный возврат к оригинальной AmneziaVPN' -ForegroundColor Cyan
    $c=Get-Checks
    if(!$c.original_ok){throw 'Оригинальный установщик отсутствует или его SHA-256 не совпадает.'}
    if($c.state.kind -eq 'unknown'){throw 'Не удалось проверить состояние системы. Не устанавливайте поверх существующего клиента.'}
    if($c.state.kind -ne 'clean'){
        Write-Host 'Отключите VPN, выйдите из трея, удалите текущий клиент через Параметры Windows. Если клиент уже удалён, перезагрузитесь и запустите этот файл снова.'
        Start-Process 'ms-settings:appsfeatures'
        exit 2
    }
    $answer=Read-Host 'Введите YES для запуска проверенного оригинального установщика'
    if($answer -cne 'YES'){exit 0}
    $p=Start-PinnedInstaller 'original'
    $p.Dispose()
    Write-Host 'Установщик запущен. После установки откройте клиент и введите Premium-ключ.'
}catch{Write-Host $_.Exception.Message -ForegroundColor Red;exit 1}
