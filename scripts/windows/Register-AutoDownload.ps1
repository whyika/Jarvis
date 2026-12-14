<#
.SYNOPSIS
  Создаёт задачу Планировщика Windows, которая каждые N минут проверяет GitHub Actions
  и автоматически скачивает новую сборку IPA в .\builds\latest (с всплывающим уведомлением).
  Права администратора не нужны: задача работает от вашего пользователя, пока вы в системе.

.EXAMPLE
  .\scripts\windows\Register-AutoDownload.ps1               # каждые 15 минут
  .\scripts\windows\Register-AutoDownload.ps1 -Minutes 30
  .\scripts\windows\Register-AutoDownload.ps1 -Unregister
#>
[CmdletBinding()]
param(
    [ValidateRange(5, 1440)][int]$Minutes = 15,
    [switch]$Unregister
)
. "$PSScriptRoot\Common.ps1"
Initialize-Log 'autodownload'

$taskName = 'Jarvis-AutoDownload'
if ($Unregister) {
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-WbLog "Задача ${taskName} удалена" -Level OK
    return
}

if (-not (Test-Command gh)) { throw 'Сначала установите GitHub CLI и выполните gh auth login' }
$scriptPath = Join-Path $PSScriptRoot 'Get-LatestBuild.ps1'
$arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scriptPath`" -Quiet -Notify"
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments -WorkingDirectory $script:RepoRoot
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes $Minutes)
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopIfGoingOnBatteries -AllowStartIfOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
Write-WbLog "Задача ${taskName}: проверка каждые $Minutes мин. Лог: $script:LogDir\download-*.log" -Level OK
Write-WbLog "Удалить: .\scripts\windows\Register-AutoDownload.ps1 -Unregister"
