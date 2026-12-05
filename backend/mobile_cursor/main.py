from __future__ import annotations

import logging
import os
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware

from .agent.orchestrator import agent_orchestrator
from .api import api_router
from .auth import ws_authenticate
from .config import get_settings
from .db import db
from .ws.manager import ws_manager

logging.basicConfig(
    level=os.getenv("LOG_LEVEL", "INFO"),
    format="%(asctime)s %(levelname)s [%(name)s] %(message)s",
)
logger = logging.getLogger("mobile_cursor")


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = get_settings()
    Path(settings.workspaces_root).mkdir(parents=True, exist_ok=True)
    Path(settings.db_path).parent.mkdir(parents=True, exist_ok=True)
    await db.connect()
    logger.info("Mobile Cursor agent ready on port %s", settings.app_port)
    yield
    await db.close()


app = FastAPI(title="Mobile Cursor Agent", version="1.0.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
app.include_router(api_router)


@app.websocket("/ws")
async def websocket_endpoint(websocket: WebSocket) -> None:
    if not await ws_authenticate(websocket):
        return
    await ws_manager.connect(websocket)
    await ws_manager.send(websocket, {"type": "hello", "payload": {"ok": True}})
    try:
        while True:
            data = await websocket.receive_json()
            msg_type = data.get("type")
            payload = data.get("payload") or {}
            if msg_type == "ping":
                await ws_manager.send(websocket, {"type": "pong", "payload": {}})
            elif msg_type == "chat_message":
                chat_id = payload.get("chat_id")
                content = payload.get("content") or ""
                if chat_id and content:
                    async def notify(event: dict) -> None:
                        await ws_manager.broadcast(event)

                    run_id = await agent_orchestrator.start_run(
                        chat_id,
                        content,
                        payload.get("profile_id"),
                        payload.get("model"),
                        notify,
                    )
                    await ws_manager.send(
                        websocket,
                        {"type": "run_accepted", "payload": {"run_id": run_id, "chat_id": chat_id}},
                    )
            elif msg_type == "subscribe":
                await ws_manager.send(websocket, {"type": "subscribed", "payload": payload})
            else:
                await ws_manager.send(
                    websocket, {"type": "error", "payload": {"message": f"Unknown type {msg_type}"}}
                )
    except WebSocketDisconnect:
        await ws_manager.disconnect(websocket)
    except Exception:
        logger.exception("WebSocket error")
        await ws_manager.disconnect(websocket)


def run() -> None:
    import uvicorn

    settings = get_settings()
    kwargs = {
        "host": settings.app_host,
        "port": settings.app_port,
        "log_level": settings.log_level.lower(),
    }
    cert = Path(settings.tls_cert)
    key = Path(settings.tls_key)
    if not settings.disable_tls and cert.exists() and key.exists():
        kwargs["ssl_certfile"] = str(cert)
        kwargs["ssl_keyfile"] = str(key)
    uvicorn.run("mobile_cursor.main:app", **kwargs)


if __name__ == "__main__":
    run()
