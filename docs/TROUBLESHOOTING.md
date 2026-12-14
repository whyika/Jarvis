# Решение проблем

## Облачная сборка

| Симптом | Где смотреть | Что делать |
|---|---|---|
| Красный шаг «Build unsigned IPA» | Summary запуска → «Сборка не удалась»; артефакт `build-logs` → `errors.txt`, `xcodebuild-build.log`; локально `Get-LatestBuild.ps1 -Logs` | Исправьте строку `file.swift:line: error:` из `errors.txt` |
| Красный шаг «Unit tests» | `test-errors.txt`, `Tests.xcresult` | Тест показывает, какая логика сломалась; временно можно запустить вручную с `run_tests = false` |
| Красный шаг «Free Apple ID … compatibility check» | Таблица в Summary, `compat-report.md` | ❌-строка объясняет причину: запрещённое entitlement, несовпадение bundle ID и т. п. |
| `Некорректный bundle ID` | шаг «Resolve bundle ID» | Только латиница, цифры, `-` и `.`; задайте `BUNDLE_ID_PREFIX` |
| Нужна другая версия Xcode | — | Run workflow → `xcode_version`, например `26.5`. Список версий — в README образа `macos-26` (runner-images) |
| `gh: … HTTP 403/404` в скриптах Windows | `logs\download-*.log` | `gh auth login`; проверьте `-Repo логин/репозиторий` |

## WatchBridge

| Симптом | Что делать |
|---|---|
| `fail to connect to usbmuxd device socket: io error` | Нет службы Apple: `Get-Service "Apple Mobile Device Service"` должна быть Running, `Test-NetConnection 127.0.0.1 -Port 27015` → True, переменная `USBMUXD_SOCKET_ADDRESS` пустая. Переустановите iTunes |
| «Multiple paired Watches found» | В приложении Watch на iPhone должны остаться одни часы; выключить или унести другие часы недостаточно |
| «Cannot read Watch information» | Обновите WatchBridge (`Install-WatchBridge.ps1`); в «Settings and logs → View logs» смотрите `kind=` у `watch step failed`: `timed out` — часы не ответили (разблокируйте их, поднесите к iPhone) |
| Нет пункта «Режим разработчика» на часах | Сначала выполните в WatchBridge запрос Developer Mode (шаг 7.3); пункт появляется после него |
| WatchBridge отклоняет IPA | Нужен IPA с `Payload/*.app/Watch/*.app`. Проверка: `Get-LatestBuild.ps1 -CheckOnly путь\к.ipa` |
| iPhone-приложение есть, на часах нет | Откройте приложение Watch на iPhone → «Доступные приложения» → «Установить»; убедитесь, что Developer Mode включён на часах; посмотрите лог WatchBridge |

## Sideloadly

| Симптом | Что делать |
|---|---|
| `Watch apps will be stripped from the IPA` | Sideloadly ставит только iPhone-часть. Для часов используйте WatchBridge |
| Приложение на часах «не видит» iPhone после установки через Sideloadly | Включена опция *Use automatic bundle ID* — bundle ID изменился. Выключите её и переустановите |
| Ошибки входа / «iTunes not found» | Установите iTunes и iCloud с сайта Apple (не из Store), перезапустите Sideloadly |

## Устройства и Apple ID

| Симптом | Что делать |
|---|---|
| «Ненадёжный разработчик» | Настройки → Основные → VPN и управление устройством → Apple ID → «Доверять» |
| Приложение не открывается через 7 дней | Подпись бесплатного аккаунта истекла: переустановите или включите автопродление в WatchBridge. Данные сохраняются |
| Приложение перестало открываться раньше срока | Сертификат мог быть отозван другим инструментом (Sideloadly ↔ WatchBridge) — переустановите тем инструментом, которым пользуетесь постоянно |
| «Maximum number of apps» / 3 приложения | Бесплатный аккаунт держит 3 активных приложения; этот IPA занимает 2. Удалите другие приложения, подписанные этим Apple ID |
| «Maximum App ID limit … 10 App IDs every 7 days» | Слишком часто меняли bundle ID. Подождите до 7 дней и больше не меняйте `BUNDLE_ID_PREFIX` |
| «Часы доступны сейчас: нет» | Нормально, если приложение на часах закрыто или экран погас: изменения доставятся через `applicationContext` при следующем запуске. Для мгновенной синхронизации держите оба приложения открытыми |
| «Приложение на часах: не найдено» | Приложение на часах не установлено или ещё ставится; см. раздел WatchBridge |

## Как собрать логи для диагностики

1. iPhone: «Счётчик» → «Логи» → «Поделиться» (или Apple Devices/iTunes → «Файлы» → «Счётчик» → `app.log`).
2. Часы: «Логи» → «Отправить на iPhone», затем на iPhone вкладка «Часы» → «Поделиться».
3. Отчёты о сбоях: `Documents/Diagnostics/*.json` (MetricKit; приходят при следующем запуске после сбоя).
4. ПК: папка `logs\` в репозитории, лог WatchBridge («Settings and logs → View logs»).
5. Облако: `Get-LatestBuild.ps1 -Logs` → `builds\logs-run<N>\`.
