#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/ios-client/MobileCursor/Resources"
mkdir -p "$DEST"
cp "$ROOT/backend/bootstrap.sh" "$DEST/bootstrap.sh"
STAGE=$(mktemp -d)
mkdir -p "$STAGE/mobile_cursor"
cp -R "$ROOT/backend/mobile_cursor/." "$STAGE/mobile_cursor/"
cp "$ROOT/backend/requirements.txt" "$ROOT/backend/pyproject.toml" "$STAGE/"
tar -czf "$DEST/agent-bundle.tar.gz" -C "$STAGE" .
rm -rf "$STAGE"
ls -lh "$DEST/bootstrap.sh" "$DEST/agent-bundle.tar.gz"
