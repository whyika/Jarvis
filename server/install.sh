#!/usr/bin/env bash
# Установка/обновление Jarvis server на VPS (Ubuntu). Запускать от обычного пользователя:
#   bash ~/jarvis/install.sh
# Node ставится в ~/.local/node (без apt), CLI — в ~/.local/npm-global.
# sudo нужен только для systemd-сервиса и маршрута в Caddy.
set -euo pipefail

APP_DIR="$HOME/jarvis"
NODE_DIR="$HOME/.local/node"
NPM_PREFIX="$HOME/.local/npm-global"
ENV_FILE="$HOME/.jarvis/jarvis.env"
# По умолчанию jarvis.<ip-с-дефисами>.sslip.io — HTTPS-сертификат Caddy получит сам.
if [[ -z "${JARVIS_DOMAIN:-}" ]]; then
  ip="$(curl -fsS4 https://api.ipify.org)"
  JARVIS_DOMAIN="jarvis.${ip//./-}.sslip.io"
fi
DOMAIN="$JARVIS_DOMAIN"

mkdir -p "$HOME/.local" "$HOME/.jarvis" "$HOME/projects"

# ---- Node.js
if [[ ! -x "$NODE_DIR/bin/node" ]]; then
  echo "==> Node.js 22 (последний LTS-выпуск ветки)"
  tmp="$(mktemp -d)"
  base="https://nodejs.org/dist/latest-v22.x"
  curl -fsSL -o "$tmp/SHASUMS256.txt" "$base/SHASUMS256.txt"
  file="$(grep -oE 'node-v22\.[0-9]+\.[0-9]+-linux-x64\.tar\.xz' "$tmp/SHASUMS256.txt" | head -1)"
  curl -fsSL -o "$tmp/$file" "$base/$file"
  (cd "$tmp" && grep " $file\$" SHASUMS256.txt | sha256sum -c -)
  rm -rf "$NODE_DIR" && mkdir -p "$NODE_DIR"
  tar -xJf "$tmp/$file" -C "$NODE_DIR" --strip-components=1
  rm -rf "$tmp"
fi
export PATH="$NPM_PREFIX/bin:$NODE_DIR/bin:$PATH"
npm config set prefix "$NPM_PREFIX" >/dev/null

if ! grep -q 'jarvis-path' "$HOME/.bashrc"; then
  echo "export PATH=\"$NPM_PREFIX/bin:$NODE_DIR/bin:\$PATH\"  # jarvis-path" >> "$HOME/.bashrc"
fi

# ---- Codex CLI и Claude Code
echo "==> Codex CLI и Claude Code"
npm install -g --no-fund --no-audit @openai/codex@latest @anthropic-ai/claude-code@latest >/dev/null
codex --version
claude --version

# ---- git по умолчанию для коммитов агентов
git config --global user.name >/dev/null 2>&1 || git config --global user.name "Jarvis"
git config --global user.email >/dev/null 2>&1 || git config --global user.email "jarvis@localhost"
git config --global init.defaultBranch main

# ---- токен и env
if [[ ! -f "$ENV_FILE" ]]; then
  echo "==> Новый токен доступа"
  umask 077
  cat > "$ENV_FILE" <<EOF
JARVIS_TOKEN=$(head -c 32 /dev/urandom | base64 | tr -d '/+=' | head -c 40)
PORT=8787
# Долгоживущий токен Claude: на ПК выполнить  claude setup-token  и вставить сюда
CLAUDE_CODE_OAUTH_TOKEN=
EOF
fi
chmod 600 "$ENV_FILE"

# ---- systemd
echo "==> systemd-сервис jarvis"
sudo tee /etc/systemd/system/jarvis.service >/dev/null <<EOF
[Unit]
Description=Jarvis server (Codex + Claude Code bridge)
After=network-online.target
Wants=network-online.target

[Service]
User=$USER
WorkingDirectory=$APP_DIR
EnvironmentFile=$ENV_FILE
Environment=PATH=$NPM_PREFIX/bin:$NODE_DIR/bin:/usr/local/bin:/usr/bin:/bin
Environment=HOME=$HOME
ExecStart=$NODE_DIR/bin/node $APP_DIR/server.js
Restart=on-failure
RestartSec=3
KillMode=mixed
TimeoutStopSec=15

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now jarvis
sudo systemctl restart jarvis

# ---- Caddy: отдельный хост с HTTPS
CADDYFILE=/etc/caddy/Caddyfile
if ! sudo grep -q "^$DOMAIN" "$CADDYFILE"; then
  echo "==> Caddy: $DOMAIN -> 127.0.0.1:8787"
  sudo cp "$CADDYFILE" "$CADDYFILE.bak-$(date +%Y%m%d%H%M%S)"
  sudo tee -a "$CADDYFILE" >/dev/null <<EOF

$DOMAIN {
	reverse_proxy 127.0.0.1:8787 {
		flush_interval -1
		transport http {
			read_timeout 120s
		}
	}
}
EOF
  sudo caddy validate --config "$CADDYFILE" --adapter caddyfile
  sudo systemctl reload caddy
fi

sleep 2
systemctl --no-pager --lines=5 status jarvis || true
echo
echo "Готово. Адрес: https://$DOMAIN"
echo "Токен: см. $ENV_FILE (JARVIS_TOKEN)"
