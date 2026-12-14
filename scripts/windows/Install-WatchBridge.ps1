<#
.SYNOPSIS
  Скачивает последний релиз WatchBridge (github.com/AdminZachary/WatchBridge) в .\tools\WatchBridge
  и проверяет контрольные суммы из SHA256SUMS.txt.

.NOTES
  WatchBridge — неофициальный open-source инструмент (MIT), WatchBridge.exe не подписан:
  при первом запуске SmartScreen покажет предупреждение («Подробнее» → «Выполнить в любом случае»).
#>
[CmdletBinding()]
param(
    [string]$Version = 'latest',
    [switch]$Launch
)
. "$PSScriptRoot\Common.ps1"
Initialize-Log 'watchbridge'

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$api = if ($Version -eq 'latest') {
    'https://api.github.com/repos/AdminZachary/WatchBridge/releases/latest'
} else {
    "https://api.github.com/repos/AdminZachary/WatchBridge/releases/tags/$Version"
}
Write-WbLog "Запрос релиза: $api"
$release = Invoke-RestMethod -Uri $api -Headers @{ 'User-Agent' = 'Jarvis-setup' }
$asset = $release.assets | Where-Object { $_.name -eq 'watchbridge-windows.zip' } | Select-Object -First 1
if (-not $asset) { throw "В релизе $($release.tag_name) нет watchbridge-windows.zip" }

$downloads = Join-Path $script:ToolsDir 'downloads'
New-Item -ItemType Directory -Force -Path $downloads | Out-Null
$zipPath = Join-Path $downloads ("watchbridge-windows-{0}.zip" -f $release.tag_name)
Write-WbLog "Скачиваю $($asset.browser_download_url)"
Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zipPath -UseBasicParsing
if ($asset.digest -and $asset.digest -like 'sha256:*') {
    $expectedZip = $asset.digest.Substring(7)
    $actualZip = (Get-FileHash $zipPath -Algorithm SHA256).Hash
    if ($actualZip -ne $expectedZip.ToUpper()) { throw "SHA-256 архива не совпадает с GitHub ($actualZip != $expectedZip)" }
    Write-WbLog 'SHA-256 архива совпадает с данными GitHub' -Level OK
}

$target = Join-Path $script:ToolsDir 'WatchBridge'
$tmp = Join-Path $script:ToolsDir 'WatchBridge.new'
if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
Expand-Archive -Path $zipPath -DestinationPath $tmp -Force

# Проверка SHA256SUMS.txt из архива
$sums = Join-Path $tmp 'SHA256SUMS.txt'
if (Test-Path $sums) {
    foreach ($line in Get-Content $sums) {
        if ($line -match '^(?<hash>[0-9a-fA-F]{64})\s+\*?(?<file>.+)$') {
            $file = Join-Path $tmp $Matches['file'].Trim()
            $actual = (Get-FileHash $file -Algorithm SHA256).Hash
            if ($actual -ne $Matches['hash'].ToUpper()) { throw "Контрольная сумма не совпала: $($Matches['file'])" }
            Write-WbLog "SHA-256 OK: $($Matches['file'])" -Level OK
        }
    }
} else {
    Write-WbLog 'В архиве нет SHA256SUMS.txt — проверка пропущена' -Level WARN
}

Get-ChildItem $tmp -Recurse | Unblock-File
if (Test-Path $target) { Remove-Item $target -Recurse -Force }
Move-Item $tmp $target
Write-WbLog "WatchBridge $($release.tag_name) установлен в $target" -Level OK

if ($Launch) { Start-Process (Join-Path $target 'WatchBridge.exe') }
