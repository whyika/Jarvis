# Джарвис: iPhone + Apple Watch

Голосовой и текстовый ассистент на iPhone и Apple Watch. Работает с подписками ChatGPT и Claude, а также даёт вайбкодить с телефона и часов.

```
iPhone / Apple Watch  ──HTTPS + токен──▶  Jarvis server (VPS)
                                           ├─ codex  (вход через аккаунт ChatGPT → лимиты подписки)
                                           └─ claude (Claude Code, токен подписки Claude)
                                           ~/projects/<проект>  ← здесь агенты правят код
```

## Режимы
| Режим | Что делает |
|---|---|
| Чат GPT | разговор через Codex CLI, без доступа к файлам |
| Чат Claude | разговор через Claude Code без инструментов |
| Codex: код | Codex правит выбранный проект на сервере |
| Claude Code | Claude Code правит выбранный проект на сервере |

На часах можно надиктовать или нарисовать запрос (Scribble). Ответ приходит коротким, озвучку можно включить или выключить. На iPhone доступны полная история, diff изменений и pull/push.

## Сервер (VPS, Ubuntu)
```bash
scp -r server/* vps:~/jarvis/
ssh vps 'bash ~/jarvis/install.sh'
```
Скрипт ставит Node 22, `@openai/codex` и `@anthropic-ai/claude-code` в домашнюю папку. Затем он создаёт systemd-сервис `jarvis` и маршрут Caddy `jarvis.<ip>.sslip.io` с HTTPS. Токен доступа лежит в `~/.jarvis/jarvis.env`.

Вход в аккаунты (один раз):
- **ChatGPT**: `ssh -t vps 'codex login --device-auth'`. Открой ссылку и введи код.
- **Claude**: на ПК выполни `claude setup-token`, затем вставь токен в `CLAUDE_CODE_OAUTH_TOKEN=` в `~/.jarvis/jarvis.env` и выполни `sudo systemctl restart jarvis`.

## Приложение
Сборка такая же, как в шаблоне WatchBridgeCounter: push → GitHub Actions → `scripts\windows\Get-LatestBuild.ps1` → WatchBridge.
Bundle ID: `io.github.<логин>.jarvis`. На iPhone открой «Настройки» и введи адрес и токен, они сами передадутся на часы.
