<#
.SYNOPSIS
  Скачивает свежую облачную сборку IPA из GitHub Actions, проверяет SHA-256 и структуру,
  показывает отчёт совместимости и (при ошибке сборки) скачивает и показывает логи.

.EXAMPLE
  .\scripts\windows\Get-LatestBuild.ps1                 # последняя успешная сборка ветки main
  .\scripts\windows\Get-LatestBuild.ps1 -Trigger        # запустить сборку в облаке, дождаться и скачать
  .\scripts\windows\Get-LatestBuild.ps1 -Wait           # дождаться текущей сборки (после git push)
  .\scripts\windows\Get-LatestBuild.ps1 -Logs           # скачать логи последнего запуска (в т.ч. упавшего)
  .\scripts\windows\Get-LatestBuild.ps1 -Source Release # без входа в gh: pre-release latest-build (публичный репозиторий)
  .\scripts\windows\Get-LatestBuild.ps1 -CheckOnly C:\path\app.ipa
#>
[CmdletBinding()]
param(
    [string]$Repo,
    [string]$Branch = 'main',
    [ValidateSet('Artifact', 'Release')][string]$Source = 'Artifact',
    [switch]$Trigger,
    [switch]$Wait,
    [switch]$Logs,
    [switch]$Force,
    [switch]$Quiet,
    [switch]$Notify,
    [switch]$Open,
    [string]$CheckOnly
)
. "$PSScriptRoot\Common.ps1"
Initialize-Log 'download'

function Show-Notification([string]$Title, [string]$Text, [string]$Icon = 'Info') {
    if (-not $Notify) { return }
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $n = New-Object System.Windows.Forms.NotifyIcon
        $n.Icon = [System.Drawing.SystemIcons]::Information
        $n.Visible = $true
        $n.ShowBalloonTip(8000, $Title, $Text, [System.Windows.Forms.ToolTipIcon]::$Icon)
        Start-Sleep -Seconds 8
        $n.Dispose()
    } catch { Write-WbLog "Уведомление не показано: $_" -Level WARN }
}

function Confirm-Ipa([string]$IpaPath, [string]$Folder) {
    $s = Test-IpaStructure -Path $IpaPath
    Write-WbLog ("IPA: {0} файлов, iPhone: {1}, Watch: {2}, подписан: {3}" -f $s.Files, $s.PhoneApp, $s.WatchApp, $s.Signed)
    if (-not $s.HasPhone) { Write-WbLog 'В IPA нет Payload/*.app — файл повреждён' -Level ERROR; return $false }
    if (-not $s.HasWatch) { Write-WbLog 'В IPA нет Watch/*.app — WatchBridge не сможет поставить приложение на часы' -Level ERROR; return $false }
    Write-WbLog 'Структура IPA подходит для WatchBridge (iPhone + Watch)' -Level OK

    if ($Folder) {
        $shaFile = Get-ChildItem $Folder -Filter '*.sha256' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($shaFile) {
            $expected = ((Get-Content $shaFile.FullName -Raw).Trim() -split '\s+')[0].ToUpper()
            $actual = (Get-FileHash $IpaPath -Algorithm SHA256).Hash
            if ($expected -ne $actual) { Write-WbLog "SHA-256 не совпадает! ожидалось $expected, получено $actual" -Level ERROR; return $false }
            Write-WbLog "SHA-256 совпадает: $actual" -Level OK
        }
        $report = Join-Path $Folder 'compat-report.json'
        if (Test-Path $report) {
            $r = Get-Content $report -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($c in $r.checks) {
                if ($c.status -eq 'FAIL') { Write-WbLog ("[совместимость] {0}: {1}" -f $c.name, $c.detail) -Level ERROR }
                elseif ($c.status -eq 'WARN') { Write-WbLog ("[совместимость] {0}: {1}" -f $c.name, $c.detail) -Level WARN }
            }
            foreach ($b in $r.bundles) { Write-WbLog ("  бандл {0}  minOS {1}  {2}" -f $b.bundleId, $b.minOS, ($b.archs -join ',')) }
            if (-not $r.ok) { return $false }
        }
    }
    return $true
}

if ($CheckOnly) {
    if (Confirm-Ipa -IpaPath (Resolve-Path $CheckOnly).Path -Folder (Split-Path (Resolve-Path $CheckOnly).Path)) { exit 0 } else { exit 1 }
}

if (-not $Repo) { $Repo = Get-RepoSlug }
if (-not $Repo) { throw 'Не удалось определить репозиторий. Укажите -Repo <логин>/<репозиторий> или настройте git remote origin.' }
Write-WbLog "Репозиторий: $Repo, ветка: $Branch, источник: $Source"
New-Item -ItemType Directory -Force -Path $script:BuildsDir | Out-Null
$latestDir = Join-Path $script:BuildsDir 'latest'
$stampFile = Join-Path $script:BuildsDir '.last-run'

# ---------- Вариант без gh: публичный pre-release ----------
if ($Source -eq 'Release') {
    $base = "https://github.com/$Repo/releases/download/latest-build"
    $dest = Join-Path $script:BuildsDir ("release-{0}" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    foreach ($f in @($script:IpaName, "$($script:IpaName).sha256", 'build-info.json')) {
        Write-WbLog "Скачиваю $base/$f"
        Invoke-WebRequest -Uri "$base/$f" -OutFile (Join-Path $dest $f) -UseBasicParsing
    }
    $ipa = Join-Path $dest $script:IpaName
    $ok = Confirm-Ipa -IpaPath $ipa -Folder $dest
    New-Item -ItemType Directory -Force -Path $latestDir | Out-Null
    Copy-Item (Join-Path $dest '*') $latestDir -Force
    Write-WbLog "Готово: $latestDir\$($script:IpaName)" -Level OK
    if ($Open) { Invoke-Item $latestDir }
    if ($ok) { exit 0 } else { exit 1 }
}

# ---------- Основной вариант: артефакты GitHub Actions через gh ----------
if (-not (Test-Command gh)) { throw 'Нужен GitHub CLI: winget install --id GitHub.cli -e, затем gh auth login' }

function Get-WorkflowRun([string]$Status) {
    $ghArgs = @('run', 'list', '--repo', $Repo, '--workflow', $script:WorkflowFile, '--branch', $Branch, '--limit', '5',
        '--json', 'databaseId,number,status,conclusion,headSha,displayTitle,createdAt,event,url')
    if ($Status) { $ghArgs += @('--status', $Status) }
    $r = Invoke-Native -Exe 'gh' -Arguments $ghArgs
    return @($r.Output | ConvertFrom-Json)
}

if ($Trigger) {
    Write-WbLog "Запускаю облачную сборку ($script:WorkflowFile @ $Branch)"
    $before = @(Get-WorkflowRun '') | Select-Object -First 1
    Invoke-Native -Exe 'gh' -Arguments @('workflow', 'run', $script:WorkflowFile, '--repo', $Repo, '--ref', $Branch) | Out-Null
    $deadline = (Get-Date).AddMinutes(2)
    do {
        Start-Sleep -Seconds 5
        $now = @(Get-WorkflowRun '') | Select-Object -First 1
    } while ((-not $now -or ($before -and $now.databaseId -eq $before.databaseId)) -and (Get-Date) -lt $deadline)
    $Wait = $true
}

if ($Wait) {
    $current = @(Get-WorkflowRun '') | Select-Object -First 1
    if ($current -and $current.status -ne 'completed') {
        Write-WbLog ("Жду сборку #{0} ({1}) — {2}" -f $current.number, $current.displayTitle, $current.url)
        Invoke-Native -Exe 'gh' -Arguments @('run', 'watch', "$($current.databaseId)", '--repo', $Repo, '--exit-status', '--interval', '15') -AllowFail | Out-Null
    }
}

$last = @(Get-WorkflowRun '') | Select-Object -First 1
if ($last -and $last.status -eq 'completed' -and $last.conclusion -ne 'success') {
    Write-WbLog ("Последняя сборка #{0} завершилась: {1}. {2}" -f $last.number, $last.conclusion, $last.url) -Level ERROR
    $Logs = $true
}

if ($Logs -and $last) {
    $logDest = Join-Path $script:BuildsDir ("logs-run{0}" -f $last.number)
    if (Test-Path $logDest) { Remove-Item $logDest -Recurse -Force }
    $r = Invoke-Native -Exe 'gh' -Arguments @('run', 'download', "$($last.databaseId)", '--repo', $Repo, '--name', 'build-logs', '--dir', $logDest) -AllowFail
    if ($r.Code -eq 0) {
        Write-WbLog "Логи сборки: $logDest" -Level OK
        foreach ($name in @('errors.txt', 'test-errors.txt')) {
            $f = Join-Path $logDest $name
            if ((Test-Path $f) -and (Get-Item $f).Length -gt 0) {
                Write-WbLog "---- $name (первые 30 строк) ----" -Level WARN
                Get-Content $f -TotalCount 30 -Encoding UTF8 | ForEach-Object { Write-WbLog $_ -Level WARN }
            }
        }
    } else {
        Write-WbLog 'Логи недоступны (сборка ещё идёт или артефакт удалён)' -Level WARN
        Invoke-Native -Exe 'gh' -Arguments @('run', 'view', "$($last.databaseId)", '--repo', $Repo, '--log-failed') -AllowFail | Out-Null
        Write-WbLog "Вывод упавших шагов записан в $script:LogFile"
    }
    if ($last.conclusion -ne 'success') { Show-Notification 'Сборка IPA упала' "Сборка #$($last.number): логи в $logDest" 'Error' }
}

$success = @(Get-WorkflowRun 'success') | Select-Object -First 1
if (-not $success) { Write-WbLog 'Нет ни одной успешной сборки' -Level ERROR; exit 1 }

$lastId = if (Test-Path $stampFile) { (Get-Content $stampFile -Raw).Trim() } else { '' }
if (-not $Force -and $lastId -eq "$($success.databaseId)" -and (Test-Path (Join-Path $latestDir $script:IpaName))) {
    Write-WbLog ("Сборка #{0} уже скачана: {1}" -f $success.number, (Join-Path $latestDir $script:IpaName)) -Level OK -Quiet:$Quiet
    exit 0
}

$dest = Join-Path $script:BuildsDir ("run{0}-{1}" -f $success.number, $success.headSha.Substring(0, 7))
if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
Write-WbLog ("Скачиваю сборку #{0} ({1}, {2})" -f $success.number, $success.displayTitle, $success.createdAt)
Invoke-Native -Exe 'gh' -Arguments @('run', 'download', "$($success.databaseId)", '--repo', $Repo, '--name', 'ipa', '--dir', $dest) | Out-Null

$ipa = Get-ChildItem $dest -Filter '*.ipa' | Select-Object -First 1
if (-not $ipa) { throw "В артефакте нет .ipa ($dest)" }
$ok = Confirm-Ipa -IpaPath $ipa.FullName -Folder $dest

if (Test-Path $latestDir) { Remove-Item $latestDir -Recurse -Force }
Copy-Item $dest $latestDir -Recurse
Set-Content -Path $stampFile -Value "$($success.databaseId)"

# Храним только 5 последних сборок
Get-ChildItem $script:BuildsDir -Directory | Where-Object { $_.Name -like 'run*' } |
    Sort-Object LastWriteTime -Descending | Select-Object -Skip 5 | Remove-Item -Recurse -Force

$info = Join-Path $latestDir 'build-info.json'
if (Test-Path $info) {
    $bi = Get-Content $info -Raw | ConvertFrom-Json
    Write-WbLog ("Bundle ID: {0} / {1}, build {2}, {3}" -f $bi.bundleIdPrefix, $bi.watchBundleId, $bi.buildNumber, $bi.xcode)
}
Write-WbLog "Готово: $(Join-Path $latestDir $ipa.Name)" -Level OK
Write-WbLog 'Дальше: WatchBridge → выбрать этот IPA (iPhone + часы) или Sideloadly (только iPhone).'
Show-Notification 'Новая сборка IPA' ("Сборка #{0} скачана в builds\latest" -f $success.number)
if ($Open) { Invoke-Item $latestDir }
if ($ok) { exit 0 } else { exit 1 }
