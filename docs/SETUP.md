# Пошаговая установка на Windows и первый запуск на устройствах

Все команды выполняются в **PowerShell** (Пуск → «PowerShell»). Если Windows не даёт запускать
скрипты, используйте форму `powershell -ExecutionPolicy Bypass -File <скрипт>` или один раз выполните
`Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.

Если проект скачан архивом, Windows помечает файлы как «из интернета». Снимите метку один раз
в папке проекта: `Get-ChildItem -Recurse | Unblock-File`.

## Шаг 0. Аккаунты

1. **GitHub** — бесплатный аккаунт на github.com.
2. **Apple ID** — бесплатный. Рекомендуется **отдельный Apple ID только для подписи приложений**:
   его пароль вы будете вводить в сторонние программы (Sideloadly, WatchBridge). На iPhone при этом
   может оставаться ваш основной Apple ID — для подписи это не обязательно один и тот же аккаунт.
   Двухфакторная аутентификация поддерживается: код придёт на доверенное устройство.

## Шаг 1. Git, GitHub CLI, VS Code

Автоматически (через winget):

```powershell
cd путь\к\WatchBridgeCounter
powershell -ExecutionPolicy Bypass -File .\scripts\windows\Setup-DevEnvironment.ps1 -Install
```

Или вручную:

```powershell
winget install --id Git.Git -e
winget install --id GitHub.cli -e
winget install --id Microsoft.VisualStudioCode -e
```

После установки **закройте и откройте PowerShell заново** и войдите в GitHub:

```powershell
gh auth login      # GitHub.com → HTTPS → Login with a web browser
git config --global user.name  "Ваше имя"
git config --global user.email "ваш-email-на-github"
```

VS Code предложит рекомендованные расширения проекта (Swift, YAML, GitHub Actions, PowerShell).
Swift-расширение на Windows даёт подсветку и автодополнение, но **SwiftUI и WatchConnectivity
есть только в SDK Apple** — настоящая компиляция и проверка выполняются в облачной сборке.

## Шаг 2. iTunes и iCloud (служба Apple Mobile Device Service)

И Sideloadly, и WatchBridge общаются с iPhone через службу **Apple Mobile Device Service**
(usbmuxd на `127.0.0.1:27015`).

1. Установите **iTunes** с сайта Apple: <https://www.apple.com/itunes/> → «Download iTunes for Windows»
   (версия с сайта, а не из Microsoft Store).
2. Установите **iCloud для Windows** с сайта Apple (нужен Sideloadly для входа в Apple ID).
3. Подключите iPhone кабелем, разблокируйте, нажмите **«Доверять этому компьютеру»**.

WatchBridge принимает и приложение **Apple Devices** из Microsoft Store, но Sideloadly в своей
инструкции для Windows требует iTunes и iCloud *с сайта Apple* — с ними работают оба инструмента.
Если у вас стоят версии из Store, удалите их перед установкой.

Проверка:

```powershell
Get-Service "Apple Mobile Device Service"   # Status: Running
Test-NetConnection 127.0.0.1 -Port 27015    # TcpTestSucceeded: True
```

## Шаг 3. Sideloadly

Скачайте установщик для Windows на <https://sideloadly.io> и установите. Sideloadly используется
для **быстрой установки только iPhone-приложения** (см. шаг 8). Для пары iPhone + часы — WatchBridge.

## Шаг 4. WatchBridge

```powershell
.\scripts\windows\Install-WatchBridge.ps1
```

Скрипт скачивает последний `watchbridge-windows.zip` с
[github.com/AdminZachary/WatchBridge/releases](https://github.com/AdminZachary/WatchBridge/releases),
сверяет SHA-256 (с данными GitHub и с `SHA256SUMS.txt` из архива) и распаковывает в `tools\WatchBridge`.
`WatchBridge.exe` не подписан — SmartScreen предупредит: «Подробнее» → «Выполнить в любом случае».
Требования WatchBridge: Windows 10 22H2 / 11 x64, Apple Mobile Device Service, WebView2 (встроен в Windows 11).

Повторная проверка всего окружения:

```powershell
.\scripts\windows\Setup-DevEnvironment.ps1
```

## Шаг 5. Репозиторий на GitHub и первая облачная сборка

```powershell
cd путь\к\WatchBridgeCounter
git init -b main
git add -A
git commit -m "Initial commit"
gh repo create WatchBridgeCounter --public --source . --remote origin --push
```

> **Публичный** репозиторий — macOS-сборки бесплатны. В приватном они расходуют включённую
> квоту GitHub (macOS-минуты дороже Linux), так что для нулевых расходов держите его публичным.

**Bundle ID.** По умолчанию сборка использует `io.github.<ваш-логин>.wbcounter`
(часы — `…wbcounter.watchkitapp`). Чтобы задать свой, один раз:

```powershell
gh variable set BUNDLE_ID_PREFIX --body "io.github.<логин>.wbcounter"
```

Выберите и **больше не меняйте**: каждый новый bundle ID расходует лимит «10 App ID за 7 дней»,
а смена ID — это новое приложение без старых данных.

Push в `main` запускает workflow **Build unsigned IPA** (около 10–15 минут). Ход сборки:
`gh run watch` или вкладка **Actions** на странице репозитория. Ручной запуск с параметрами:
**Actions → Build unsigned IPA → Run workflow**.

## Шаг 6. Скачивание сборки

```powershell
.\scripts\windows\Get-LatestBuild.ps1 -Wait -Open
```

Скрипт дождётся сборки, скачает артефакт `ipa` в `builds\run<N>-<commit>\` и копию в
`builds\latest\`, проверит SHA-256 и структуру IPA, выведет предупреждения отчёта
совместимости. Если сборка упала — скачает `build-logs` и покажет первые ошибки.

Другие режимы:

| Команда | Что делает |
|---|---|
| `Get-LatestBuild.ps1 -Trigger` | запустить облачную сборку, дождаться, скачать |
| `Get-LatestBuild.ps1 -Logs` | скачать логи последнего запуска |
| `Get-LatestBuild.ps1 -Source Release` | скачать с pre-release `latest-build` без входа в `gh` |
| `Register-AutoDownload.ps1` | **автоскачивание**: задача Планировщика каждые 15 мин скачивает новые сборки и показывает уведомление |
| `Register-AutoDownload.ps1 -Unregister` | выключить автоскачивание |

В VS Code то же самое: **Terminal → Run Task…** (задача по умолчанию `Ctrl+Shift+B` — push + сборка + скачивание).

## Шаг 7. Установка на iPhone и Apple Watch через WatchBridge

Подготовка: часы сопряжены с iPhone (только **одни** часы в приложении Watch — иначе WatchBridge
остановится), оба устройства заряжены, iPhone подключён **кабелем**.

1. Запустите `tools\WatchBridge\WatchBridge.exe` (или задачу VS Code «Открыть WatchBridge»).
2. Выберите iPhone в списке устройств.
3. **Режим разработчика на часах.** Нажмите «Pair Watch» (сопряжение) и подтвердите доверие **на часах**.
   Нажмите запрос переключателя Developer Mode. Затем **на часах**: Настройки → Конфиденциальность
   и безопасность → Режим разработчика → включить → перезагрузка → подтвердить. Вернитесь в
   WatchBridge и нажмите **«Check again»**. (WatchBridge сам ничего не включает и не перезагружает.)
4. Войдите своим (отдельным) Apple ID.
5. Выберите `builds\latest\WatchBridgeCounter-unsigned.ipa` и запустите подпись и установку.
   WatchBridge проверит, что внутри есть iPhone-приложение и `Watch/*.app`, переподпишет,
   поставит приложение на iPhone, затем на часы.
6. **Режим разработчика на iPhone** (если ещё не включён): Настройки → Конфиденциальность и
   безопасность → Режим разработчика → включить → перезагрузка → «Включить».
7. **Доверие сертификату:** на iPhone Настройки → Основные → VPN и управление устройством →
   ваш Apple ID → «Доверять».
8. Откройте «Счётчик» на iPhone, затем на часах (список приложений). Первый запуск на часах
   может занять до минуты.

После первой настройки по USB в WatchBridge можно включить установку и продление по **Wi-Fi**
и **автопродление** до истечения 7 дней (иконка в трее, опция автозапуска при входе в систему).

## Шаг 8. (По желанию) Быстрая установка только на iPhone через Sideloadly

Удобно, когда меняется только iPhone-часть.

1. Подключите iPhone, запустите Sideloadly, перетащите IPA из `builds\latest\`.
2. Введите Apple ID — **тот же**, что в WatchBridge.
3. **Advanced options:** выключите *Use automatic bundle ID* и оставьте bundle ID из сборки
   (`io.github.<логин>.wbcounter`). Иначе Sideloadly сменит ID, и связь с часами пропадёт.
4. Start. В логе Sideloadly может быть строка `Watch apps will be stripped from the IPA` — это
   значит, что приложение для часов будет удалено при установке. Для часов используйте WatchBridge (шаг 7).

> Не устанавливайте одно и то же приложение попеременно разными инструментами без нужды: каждый
> может выпустить свой сертификат разработчика и отозвать чужой — тогда приложение перестанет
> открываться до переустановки. Рекомендуемая схема: **WatchBridge — основной инструмент**,
> Sideloadly — разовые проверки iPhone-части.

## Шаг 9. Ежедневный цикл разработки

1. Правите Swift-код в VS Code.
2. `Ctrl+Shift+B` → «Push + облачная сборка + скачать IPA» (или `git commit` + `git push` и
   `Get-LatestBuild.ps1 -Wait`). Ошибки компиляции видны в выводе, в `logs\` и на странице Actions.
3. В WatchBridge выбираете новый IPA → установка поверх: данные сохраняются, пока bundle ID и
   Apple ID те же.
4. Проверяете по [чек-листу](TESTING.md).
