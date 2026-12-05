#!/usr/bin/env bash
# Mobile Cursor — Zero-touch Ubuntu VPS bootstrap
# Streamed over SSH from the iOS client. Emits machine-readable progress lines:
#   PROGRESS <0-100> <message>
#   TOKEN <bearer>
#   URL <wss-url>
#   DONE
#   ERROR <message>

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
INSTALL_ROOT="${INSTALL_ROOT:-/opt/mobile-cursor}"
WORKSPACES_ROOT="${WORKSPACES_ROOT:-/opt/ai-workspaces}"
APP_PORT="${APP_PORT:-8443}"
SWAP_SIZE_MB="${SWAP_SIZE_MB:-4096}"
BUNDLE_DIR="${BUNDLE_DIR:-/tmp/mobile-cursor-bundle}"

progress() { echo "PROGRESS $1 $2"; }
fail() { echo "ERROR $1"; exit 1; }

trap 'fail "bootstrap failed at line $LINENO"' ERR

progress 2 "Detecting OS…"
if [[ ! -f /etc/os-release ]]; then fail "Not a Linux system"; fi
# shellcheck disable=SC1091
. /etc/os-release
[[ "${ID:-}" == "ubuntu" ]] || fail "Ubuntu 22.04/24.04 required (got ${ID:-unknown})"

progress 5 "Updating apt packages…"
apt-get update -y -qq
apt-get install -y -qq \
  ca-certificates curl gnupg lsb-release software-properties-common \
  git python3 python3-venv python3-pip python3-dev build-essential \
  nodejs npm tmux openssl ufw jq unzip rsync \
  || apt-get install -y -qq ca-certificates curl git python3 python3-venv python3-pip \
     build-essential tmux openssl jq unzip rsync

progress 15 "Ensuring Node.js 20+…"
NODE_MAJOR="$(node -v 2>/dev/null | sed 's/v\([0-9]*\).*/\1/' || echo 0)"
if [[ "${NODE_MAJOR}" -lt 18 ]]; then
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
  apt-get install -y -qq nodejs
fi

progress 20 "Installing Docker…"
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
  systemctl enable --now docker || true
fi
if ! command -v docker-compose >/dev/null 2>&1 && ! docker compose version >/dev/null 2>&1; then
  apt-get install -y -qq docker-compose-plugin || true
fi

progress 30 "Installing uv…"
if ! command -v uv >/dev/null 2>&1; then
  curl -LsSf https://astral.sh/uv/install.sh | sh
  export PATH="$HOME/.local/bin:/root/.local/bin:$PATH"
  # system-wide symlink
  if [[ -x /root/.local/bin/uv ]]; then
    ln -sf /root/.local/bin/uv /usr/local/bin/uv
  elif [[ -x "$HOME/.local/bin/uv" ]]; then
    ln -sf "$HOME/.local/bin/uv" /usr/local/bin/uv
  fi
fi

progress 35 "Creating 4GB swap (if missing)…"
if ! swapon --show | grep -q .; then
  if [[ ! -f /swapfile ]]; then
    fallocate -l "${SWAP_SIZE_MB}M" /swapfile || dd if=/dev/zero of=/swapfile bs=1M count="${SWAP_SIZE_MB}"
    chmod 600 /swapfile
    mkswap /swapfile
  fi
  swapon /swapfile || true
  if ! grep -q '/swapfile' /etc/fstab; then
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
  fi
  sysctl -w vm.swappiness=10 >/dev/null || true
fi

progress 40 "Preparing install directories…"
mkdir -p "${INSTALL_ROOT}"/{app,data,certs,logs}
mkdir -p "${WORKSPACES_ROOT}"
chmod 700 "${INSTALL_ROOT}/data" "${INSTALL_ROOT}/certs"

progress 45 "Deploying application code…"
if [[ -d "${BUNDLE_DIR}/mobile_cursor" ]]; then
  rsync -a --delete "${BUNDLE_DIR}/mobile_cursor/" "${INSTALL_ROOT}/app/mobile_cursor/"
  cp -f "${BUNDLE_DIR}/requirements.txt" "${INSTALL_ROOT}/app/requirements.txt" 2>/dev/null || true
  cp -f "${BUNDLE_DIR}/pyproject.toml" "${INSTALL_ROOT}/app/pyproject.toml" 2>/dev/null || true
elif [[ -d "${BUNDLE_DIR}/backend/mobile_cursor" ]]; then
  rsync -a --delete "${BUNDLE_DIR}/backend/mobile_cursor/" "${INSTALL_ROOT}/app/mobile_cursor/"
  cp -f "${BUNDLE_DIR}/backend/requirements.txt" "${INSTALL_ROOT}/app/requirements.txt"
else
  fail "Bundle not found at ${BUNDLE_DIR}"
fi

# Ensure package entry
mkdir -p "${INSTALL_ROOT}/app"
cat > "${INSTALL_ROOT}/app/run.py" <<'PY'
from mobile_cursor.main import run
if __name__ == "__main__":
    run()
PY

progress 55 "Creating Python venv and installing deps…"
python3 -m venv "${INSTALL_ROOT}/.venv"
# shellcheck disable=SC1091
source "${INSTALL_ROOT}/.venv/bin/activate"
pip install -q --upgrade pip wheel
if [[ -f "${INSTALL_ROOT}/app/requirements.txt" ]]; then
  pip install -q -r "${INSTALL_ROOT}/app/requirements.txt"
else
  pip install -q fastapi "uvicorn[standard]" websockets httpx pydantic aiosqlite \
    litellm anthropic google-generativeai mcp cryptography orjson docker \
    sse-starlette python-multipart
fi

progress 65 "Generating Bearer token and TLS cert…"
ENV_FILE="${INSTALL_ROOT}/.env"
if [[ -f "${ENV_FILE}" ]] && grep -q '^BEARER_TOKEN=' "${ENV_FILE}"; then
  BEARER_TOKEN="$(grep '^BEARER_TOKEN=' "${ENV_FILE}" | cut -d= -f2-)"
else
  BEARER_TOKEN="$(openssl rand -hex 32)"
fi

FERNET_KEY="$(python3 - <<'PY'
from cryptography.fernet import Fernet
print(Fernet.generate_key().decode())
PY
)"

CERT="${INSTALL_ROOT}/certs/cert.pem"
KEY="${INSTALL_ROOT}/certs/key.pem"
if [[ ! -f "${CERT}" || ! -f "${KEY}" ]]; then
  openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "${KEY}" -out "${CERT}" -days 3650 \
    -subj "/CN=mobile-cursor/O=MobileCursor/C=US" \
    -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" 2>/dev/null \
    || openssl req -x509 -newkey rsa:2048 -nodes \
         -keyout "${KEY}" -out "${CERT}" -days 3650 \
         -subj "/CN=mobile-cursor"
fi

PUBLIC_IP="$(curl -4 -fsS --max-time 5 ifconfig.me 2>/dev/null || curl -4 -fsS --max-time 5 icanhazip.com 2>/dev/null || hostname -I | awk '{print $1}')"

cat > "${ENV_FILE}" <<EOF
BEARER_TOKEN=${BEARER_TOKEN}
FERNET_KEY=${FERNET_KEY}
APP_HOST=0.0.0.0
APP_PORT=${APP_PORT}
INSTALL_ROOT=${INSTALL_ROOT}
WORKSPACES_ROOT=${WORKSPACES_ROOT}
TLS_CERT=${CERT}
TLS_KEY=${KEY}
DB_PATH=${INSTALL_ROOT}/data/mobile_cursor.db
LOG_LEVEL=INFO
EOF
chmod 600 "${ENV_FILE}"

progress 75 "Writing systemd unit…"
cat > /etc/systemd/system/mobile-cursor.service <<EOF
[Unit]
Description=Mobile Cursor Agent Backend
After=network-online.target docker.service
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${INSTALL_ROOT}/app
EnvironmentFile=${ENV_FILE}
Environment=PYTHONPATH=${INSTALL_ROOT}/app
ExecStart=${INSTALL_ROOT}/.venv/bin/python -m mobile_cursor.main
Restart=always
RestartSec=3
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable mobile-cursor.service
systemctl restart mobile-cursor.service

progress 85 "Opening firewall port ${APP_PORT}…"
if command -v ufw >/dev/null 2>&1; then
  ufw allow "${APP_PORT}/tcp" >/dev/null 2>&1 || true
fi

progress 92 "Waiting for health endpoint…"
READY=0
for i in $(seq 1 30); do
  if curl -k -fsS -H "Authorization: Bearer ${BEARER_TOKEN}" \
      "https://127.0.0.1:${APP_PORT}/api/health" >/dev/null 2>&1; then
    READY=1
    break
  fi
  sleep 1
done
[[ "${READY}" -eq 1 ]] || fail "Service did not become healthy"

WSS_URL="wss://${PUBLIC_IP}:${APP_PORT}/ws"
HTTPS_URL="https://${PUBLIC_IP}:${APP_PORT}"

progress 100 "Bootstrap complete"
echo "TOKEN ${BEARER_TOKEN}"
echo "URL ${WSS_URL}"
echo "HTTPS ${HTTPS_URL}"
echo "DONE"
