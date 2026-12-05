# Mobile Cursor — Architecture

## Overview

Monorepo: native iOS Liquid Glass client + autonomous Python agent on Ubuntu VPS.

```
┌─────────────────────┐         WSS / HTTPS          ┌──────────────────────────┐
│  iOS Client         │◄────────────────────────────►│  VPS Agent (FastAPI)     │
│  SwiftUI            │   Bearer token + TLS         │  /opt/mobile-cursor      │
│  Live Activities    │                              │                          │
│  Citadel SSH        │── SSH bootstrap ─────────────►│  bootstrap.sh → systemd  │
└─────────────────────┘                              └────────────┬─────────────┘
                                                                  │
                     ┌────────────────────────────────────────────┼──────────────┐
                     │                                            │              │
              ┌──────▼──────┐  ┌──────────────┐  ┌───────────────▼──┐  ┌────────▼────────┐
              │ LLM Router  │  │ Chat Workspace│  │ MCP Manager      │  │ Context Compres.│
              │ LiteLLM+    │  │ /opt/ai-ws/*  │  │ stdio/SSE/HTTP   │  │ Rolling Summary │
              │ adapters    │  │ git+tmux      │  │                  │  │ SQLite state    │
              └─────────────┘  └──────────────┘  └──────────────────┘  └─────────────────┘
```

## Directories

| Path | Purpose |
|------|---------|
| `/backend` | FastAPI agent, bootstrap, systemd unit |
| `/ios-client` | SwiftUI app + Live Activity widget + XcodeGen |
| `/.github/workflows` | Unsigned IPA CI |
| `/docs` | Architecture & schema |

## Runtime layout on VPS

```
/opt/mobile-cursor/          # agent install root
  app/                       # Python package
  .venv/
  data/mobile_cursor.db      # SQLite
  certs/                     # self-signed TLS
  .env                       # BEARER_TOKEN, ports
/opt/ai-workspaces/{chat_id}/
  .git/  (optional)
  .env
  workspace files...
```

## Zero-touch provisioning

1. iOS collects SSH credentials → Citadel SSH session
2. Streams `bootstrap.sh` + app tarball
3. Script installs docker/node/uv/swap/TLS/systemd
4. Returns `BEARER_TOKEN` + WSS URL; iOS stores in Keychain
5. Subsequent traffic: WSS chat + REST for settings

## Chat workspace lifecycle

- Create chat → mkdir + sqlite row + optional tmux session
- Agent tools: read/write/edit, shell, git, tests, deploy
- Dangerous ops → approval card on iOS (HITL)
- Return after weeks → restore path, env, tmux attach

## Context compression

System prompt assembly:
`[System] + [Structured Summary] + [File Tree] + [Last N messages]`

Background model periodically compresses older turns into structured state in SQLite.

## Live Activities / Dynamic Island

- Work runs on VPS; app kill does **not** stop agent jobs
- iOS starts `ActivityKit` Live Activity when a run begins
- Island shows elapsed minutes while `running`; checkmark when `completed`/`failed`
- Updates via WebSocket while foregrounded; APNs push token optional for background refresh

## Security

- Bearer auth on all API/WS
- TLS (self-signed or user cert)
- HITL gate for destructive commands
- API keys encrypted at rest (Fernet with machine key)
