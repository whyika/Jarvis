# Общие функции для скриптов Windows. Подключается через: . "$PSScriptRoot\Common.ps1"
# Совместимо с Windows PowerShell 5.1 и PowerShell 7+.

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { Write-Verbose 'Console encoding unchanged' }
$OutputEncoding = [System.Text.Encoding]::UTF8

$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:LogDir = Join-Path $script:RepoRoot 'logs'
$script:ToolsDir = Join-Path $script:RepoRoot 'tools'
$script:BuildsDir = Join-Path $script:RepoRoot 'builds'
$script:WorkflowFile = 'build-ipa.yml'
$script:IpaName = 'Jarvis-unsigned.ipa'
$script:LogFile = $null

function Initialize-Log([string]$Name) {
    New-Item -ItemType Directory -Force -Path $script:LogDir | Out-Null
    $script:LogFile = Join-Path $script:LogDir ("{0}-{1}.log" -f $Name, (Get-Date -Format 'yyyyMMdd'))
    Write-WbLog "===== $Name, PowerShell $($PSVersionTable.PSVersion) ====="
}

function Write-WbLog {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERROR')][string]$Level = 'INFO',
        [switch]$Quiet
    )
    $line = '{0} {1,-5} {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    if ($script:LogFile) { Add-Content -Path $script:LogFile -Value $line -Encoding UTF8 }
    if ($Quiet -and $Level -in @('INFO', 'OK')) { return }
    $color = switch ($Level) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'ERROR' { 'Red' } default { 'Gray' } }
    Write-Host $line -ForegroundColor $color
}

function Test-Command([string]$Name) {
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

function Invoke-Native {
    # Запуск внешней программы: stdout и stderr раздельно, код возврата, запись в лог.
    # В Windows PowerShell 5.1 stderr при $ErrorActionPreference='Stop' превращается в исключение,
    # поэтому внутри функции временно используем 'Continue'.
    param([Parameter(Mandatory)][string]$Exe, [string[]]$Arguments = @(), [switch]$AllowFail)
    Write-WbLog ("> {0} {1}" -f $Exe, ($Arguments -join ' '))
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $all = & $Exe @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    $stdout = @($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join "`n"
    $stderr = @($all | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join "`n"
    if ($script:LogFile) {
        if ($stdout) { Add-Content -Path $script:LogFile -Value $stdout -Encoding UTF8 }
        if ($stderr) { Add-Content -Path $script:LogFile -Value ("[stderr] " + $stderr) -Encoding UTF8 }
    }
    if ($code -ne 0 -and -not $AllowFail) {
        throw ("{0} завершился с кодом {1}: {2}" -f $Exe, $code, $stderr)
    }
    return [pscustomobject]@{ Code = $code; Output = $stdout; Error = $stderr }
}

function Get-RepoSlug {
    # owner/repo из git remote origin (https или ssh).
    if (-not (Test-Command git)) { return $null }
    # Не репозиторий или нет origin — git пишет в stderr; в PS 5.1 при 'Stop' это исключение.
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $url = (& git -C $script:RepoRoot remote get-url origin 2>$null) } catch { $url = $null }
    finally { $ErrorActionPreference = $prev }
    if (-not $url) { return $null }
    if ($url -match 'github\.com[:/](?<slug>[^/]+/[^/]+?)(\.git)?/?$') { return $Matches['slug'] }
    return $null
}

function Test-IpaStructure {
    # Быстрая проверка IPA без macOS: есть ли iPhone-приложение и встроенное приложение часов.
    param([Parameter(Mandatory)][string]$Path)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $names = @($zip.Entries | ForEach-Object { $_.FullName })
    } finally {
        $zip.Dispose()
    }
    $phone = @($names | Where-Object { $_ -match '^Payload/[^/]+\.app/Info\.plist$' })
    $watch = @($names | Where-Object { $_ -match '^Payload/[^/]+\.app/Watch/[^/]+\.app/Info\.plist$' })
    $signed = @($names | Where-Object { $_ -match '/_CodeSignature/' }).Count -gt 0
    return [pscustomobject]@{
        PhoneApp = ($phone | ForEach-Object { ($_ -split '/')[1] }) -join ', '
        WatchApp = ($watch | ForEach-Object { ($_ -split '/')[3] }) -join ', '
        HasPhone = ($phone.Count -eq 1)
        HasWatch = ($watch.Count -eq 1)
        Signed   = $signed
        Files    = $names.Count
    }
}
