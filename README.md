# Mobile Cursor

Нативный iOS‑клиент (Liquid Glass + Dynamic Island / Live Activities) и автономный Python‑агент для Ubuntu VPS.

## Структура

```
backend/          FastAPI + WebSocket агент, bootstrap.sh
ios-client/       SwiftUI приложение (XcodeGen project.yml)
docs/             Архитектура и схема SQLite
.github/workflows Сборка неподписанного .ipa
```

## Быстрый старт бэкенда (локально)

```bash
cd backend
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
export MOBILE_CURSOR_DEV=1 BEARER_TOKEN=dev-token
export PYTHONPATH=$PWD
python -m mobile_cursor.main
```

## Zero-touch VPS

В приложении: **Настройки → VPS** → IP / SSH → «Подключить и настроить сервер».
iOS по SSH загружает `bootstrap.sh` + agent bundle, ставит Docker/Node/uv/swap/TLS/systemd и сохраняет Bearer token в Keychain.

## Dynamic Island

Пока агент работает на VPS, Live Activity показывает минуты (`Nm`). По завершении — галочка.
Закрытие приложения **не останавливает** работу агента (выполнение на сервере).

## Сборка IPA без Mac

GitHub Actions (`.github/workflows/build-ios.yml`) на `macos-15`:
XcodeGen → unsigned `xcodebuild` → `Payload` → `MobileCursor.ipa` → Artifacts / Release.

Установка: SideStore / AltStore / TrollStore (подпишите IPA своим сертификатом при необходимости).
