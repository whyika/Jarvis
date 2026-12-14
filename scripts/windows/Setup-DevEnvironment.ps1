<#
.SYNOPSIS
  Проверяет и (с -Install) устанавливает всё, что нужно на Windows для разработки iOS/watchOS
  без Mac: Git, GitHub CLI, VS Code (+ расширения), Apple Mobile Device Service, Sideloadly, WatchBridge.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\windows\Setup-DevEnvironment.ps1
  powershell -ExecutionPolicy Bypass -File .\scripts\windows\Setup-DevEnvironment.ps1 -Install
#>
[CmdletBinding()]
param(
    [switch]$Install,
    [switch]$SkipVSCode
)
. "$PSScriptRoot\Common.ps1"
Initialize-Log 'setup'

$results = New-Object System.Collections.Generic.List[object]
function Add-Result([string]$Item, [string]$State, [string]$Hint = '') {
    $results.Add([pscustomobject]@{ 'Компонент' = $Item; 'Статус' = $State; 'Что сделать' = $Hint })
    $level = switch ($State) { 'OK' { 'OK' } 'НЕТ' { 'WARN' } default { 'WARN' } }
    Write-WbLog ("{0}: {1} {2}" -f $Item, $State, $Hint) -Level $level
}

function Get-InstalledProgram([string]$Pattern) {
    $keys = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    Get-ItemProperty $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like $Pattern } |
        Select-Object -First 1 DisplayName, DisplayVersion, InstallLocation
}

function Install-WithWinget([string]$Id, [string]$Name) {
    if (-not (Test-Command winget)) {
        Write-WbLog "winget не найден — установите «App Installer» из Microsoft Store или поставьте $Name вручную" -Level WARN
        return $false
    }
    Write-WbLog "Устанавливаю $Name ($Id) через winget..."
    $r = Invoke-Native -Exe 'winget' -Arguments @('install', '--id', $Id, '-e', '--source', 'winget', '--accept-package-agreements', '--accept-source-agreements') -AllowFail
    if ($r.Code -eq 0) { Write-WbLog "$Name установлен. Перезапустите терминал, чтобы обновился PATH." -Level OK; return $true }
    Write-WbLog "winget вернул код $($r.Code) для $Name" -Level WARN
    return $false
}

# --- Система ---
$os = Get-CimInstance Win32_OperatingSystem
Write-WbLog ("Windows: {0} build {1}, {2}" -f $os.Caption, $os.BuildNumber, $env:PROCESSOR_ARCHITECTURE)
if ([int]$os.BuildNumber -lt 19045) {
    Add-Result 'Windows 10 22H2+ / 11' 'НЕТ' 'WatchBridge требует Windows 10 22H2 или Windows 11'
} elseif ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    Add-Result 'Windows x64' 'НЕТ' 'WatchBridge собирается только под x86_64'
} else {
    Add-Result 'Windows 10 22H2+ / 11 x64' 'OK'
}

# --- Git, GitHub CLI, VS Code ---
$tools = @(
    @{ Cmd = 'git'; Id = 'Git.Git'; Name = 'Git' },
    @{ Cmd = 'gh'; Id = 'GitHub.cli'; Name = 'GitHub CLI' }
)
if (-not $SkipVSCode) { $tools += @{ Cmd = 'code'; Id = 'Microsoft.VisualStudioCode'; Name = 'Visual Studio Code' } }
foreach ($t in $tools) {
    if (Test-Command $t.Cmd) {
        Add-Result $t.Name 'OK'
    } elseif ($Install -and (Install-WithWinget $t.Id $t.Name)) {
        Add-Result $t.Name 'УСТАНОВЛЕН' 'перезапустите терминал'
    } else {
        Add-Result $t.Name 'НЕТ' "winget install --id $($t.Id) -e"
    }
}

if (Test-Command gh) {
    $auth = Invoke-Native -Exe 'gh' -Arguments @('auth', 'status') -AllowFail
    if ($auth.Code -eq 0) { Add-Result 'Вход в GitHub CLI' 'OK' } else { Add-Result 'Вход в GitHub CLI' 'НЕТ' 'gh auth login' }
}

if ((Test-Command code) -and -not $SkipVSCode) {
    $wanted = @('swiftlang.swift-vscode', 'redhat.vscode-yaml', 'github.vscode-github-actions', 'ms-vscode.powershell')
    $have = @(& code --list-extensions 2>$null)
    foreach ($ext in $wanted) {
        if ($have -contains $ext) { continue }
        if ($Install) {
            Invoke-Native -Exe 'code' -Arguments @('--install-extension', $ext) -AllowFail | Out-Null
        } else {
            Write-WbLog "Рекомендуемое расширение VS Code не установлено: $ext" -Level WARN
        }
    }
    Add-Result 'Расширения VS Code' 'OK' 'Swift-расширение даёт подсветку; полная проверка кода — в облачной сборке'
}

# --- Apple Mobile Device Service (USB/Wi-Fi связь с iPhone) ---
$amds = Get-Service -Name 'Apple Mobile Device Service' -ErrorAction SilentlyContinue
$itunes = Get-InstalledProgram 'iTunes*'
$icloud = Get-InstalledProgram 'iCloud*'
$storeItunes = Get-AppxPackage -Name '*AppleInc.iTunes*' -ErrorAction SilentlyContinue
$storeDevices = Get-AppxPackage -Name '*AppleDevices*' -ErrorAction SilentlyContinue
if ($itunes) { Write-WbLog "iTunes (с сайта Apple): $($itunes.DisplayVersion)" }
if ($icloud) { Write-WbLog "iCloud (с сайта Apple): $($icloud.DisplayVersion)" }
if ($storeItunes) { Write-WbLog 'Найден iTunes из Microsoft Store' -Level WARN }
if ($storeDevices) { Write-WbLog 'Найдено приложение Apple Devices из Microsoft Store' }

if ($amds -and $amds.Status -eq 'Running') {
    Add-Result 'Apple Mobile Device Service' 'OK'
} elseif ($amds) {
    Add-Result 'Apple Mobile Device Service' 'ОСТАНОВЛЕН' 'Start-Service "Apple Mobile Device Service" (от администратора)'
} else {
    Add-Result 'Apple Mobile Device Service' 'НЕТ' 'Установите iTunes и iCloud с apple.com (не из Store) — нужно и Sideloadly, и WatchBridge'
}
try {
    $port = Test-NetConnection -ComputerName 127.0.0.1 -Port 27015 -WarningAction SilentlyContinue
    if ($port.TcpTestSucceeded) { Add-Result 'usbmuxd 127.0.0.1:27015' 'OK' } else { Add-Result 'usbmuxd 127.0.0.1:27015' 'НЕТ' 'служба Apple не слушает порт — см. FAQ WatchBridge' }
} catch { Write-WbLog "Не удалось проверить порт 27015: $_" -Level WARN }
if ($env:USBMUXD_SOCKET_ADDRESS) { Add-Result 'USBMUXD_SOCKET_ADDRESS' 'ЗАДАНА' 'удалите эту переменную окружения' }

# --- Sideloadly ---
$sideloadly = Get-InstalledProgram 'Sideloadly*'
$sideloadlyExe = @("$env:LOCALAPPDATA\Sideloadly\sideloadly.exe", "$env:ProgramFiles\Sideloadly\sideloadly.exe", "${env:ProgramFiles(x86)}\Sideloadly\sideloadly.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if ($sideloadly) { Add-Result 'Sideloadly' 'OK' $sideloadly.DisplayVersion }
elseif ($sideloadlyExe) { Add-Result 'Sideloadly' 'OK' $sideloadlyExe }
else { Add-Result 'Sideloadly' 'НЕТ' 'скачайте установщик для Windows на https://sideloadly.io' }

# --- WatchBridge ---
$wb = Join-Path $script:ToolsDir 'WatchBridge\WatchBridge.exe'
if (Test-Path $wb) {
    $ver = ''
    $buildJson = Join-Path $script:ToolsDir 'WatchBridge\BUILD.json'
    if (Test-Path $buildJson) { $ver = (Get-Content $buildJson -Raw | ConvertFrom-Json).version }
    Add-Result 'WatchBridge' 'OK' $ver
} elseif ($Install) {
    & "$PSScriptRoot\Install-WatchBridge.ps1"
    Add-Result 'WatchBridge' 'УСТАНОВЛЕН' $wb
} else {
    Add-Result 'WatchBridge' 'НЕТ' '.\scripts\windows\Install-WatchBridge.ps1'
}

# --- WebView2 (нужен WatchBridge; встроен в Windows 11) ---
$wv2 = Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}' -ErrorAction SilentlyContinue
if ($wv2) { Add-Result 'WebView2 Runtime' 'OK' $wv2.pv } else { Add-Result 'WebView2 Runtime' 'НЕ НАЙДЕН' 'на Windows 11 обычно встроен; иначе winget install Microsoft.EdgeWebView2Runtime' }

# --- Репозиторий ---
$slug = Get-RepoSlug
if ($slug) { Add-Result 'GitHub-репозиторий' 'OK' $slug } else { Add-Result 'GitHub-репозиторий' 'НЕТ' 'git remote add origin https://github.com/<логин>/Jarvis.git' }

Write-Host ''
$results | Format-Table -AutoSize -Wrap
Write-WbLog "Лог: $script:LogFile"
