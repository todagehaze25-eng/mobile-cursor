from __future__ import annotations

import uuid

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel

from ..auth import require_bearer
from ..db import db, jdumps, jloads, utcnow
from ..mcp.catalog import MCP_PRESETS
from ..mcp.client import mcp_manager
from ..models import MCPServerCreate, MCPServerOut

router = APIRouter(prefix="/mcp", tags=["mcp"])


def _out(row: dict) -> MCPServerOut:
    return MCPServerOut(
        id=row["id"],
        name=row["name"],
        transport=row["transport"],
        command=row.get("command"),
        args=jloads(row.get("args_json"), []) or [],
        env=jloads(row.get("env_json"), {}) or {},
        url=row.get("url"),
        headers=jloads(row.get("headers_json"), {}) or {},
        preset_key=row.get("preset_key"),
        enabled_global=bool(row.get("enabled_global")),
        created_at=row["created_at"],
        updated_at=row["updated_at"],
    )


@router.get("/presets")
async def presets(_: str = Depends(require_bearer)) -> list[dict]:
    return MCP_PRESETS


@router.get("/servers", response_model=list[MCPServerOut])
async def list_servers(_: str = Depends(require_bearer)) -> list[MCPServerOut]:
    rows = await db.fetchall("SELECT * FROM mcp_servers ORDER BY name ASC")
    return [_out(r) for r in rows]


@router.post("/servers", response_model=MCPServerOut)
async def create_server(body: MCPServerCreate, _: str = Depends(require_bearer)) -> MCPServerOut:
    sid = str(uuid.uuid4())
    now = utcnow()
    await db.execute(
        """
        INSERT INTO mcp_servers
        (id, name, transport, command, args_json, env_json, url, headers_json, preset_key, enabled_global, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            sid,
            body.name,
            body.transport,
            body.command,
            jdumps(body.args),
            jdumps(body.env),
            body.url,
            jdumps(body.headers),
            body.preset_key,
            1 if body.enabled_global else 0,
            now,
            now,
        ),
    )
    row = await db.fetchone("SELECT * FROM mcp_servers WHERE id=?", (sid,))
    assert row
    return _out(row)


class PresetInstall(BaseModel):
    preset_key: str
    env: dict[str, str] = {}


@router.post("/servers/from-preset", response_model=MCPServerOut)
async def install_preset(body: PresetInstall, _: str = Depends(require_bearer)) -> MCPServerOut:
    preset = next((p for p in MCP_PRESETS if p["key"] == body.preset_key), None)
    if not preset:
        raise HTTPException(404, "Unknown preset")
    # Map known env field names
    env = dict(body.env)
    if preset["key"] == "postgres" and "POSTGRES_CONNECTION_STRING" in env:
        # server-postgres often wants connection string as arg
        args = list(preset["args"]) + [env.pop("POSTGRES_CONNECTION_STRING")]
    else:
        args = list(preset["args"])
    create = MCPServerCreate(
        name=preset["name"],
        transport=preset["transport"],
        command=preset["command"],
        args=args,
        env=env,
        preset_key=preset["key"],
    )
    return await create_server(create, _)


@router.delete("/servers/{server_id}")
async def delete_server(server_id: str, _: str = Depends(require_bearer)) -> dict:
    await mcp_manager.stop_server(server_id)
    await db.execute("DELETE FROM mcp_servers WHERE id=?", (server_id,))
    return {"ok": True}


class ToggleBody(BaseModel):
    enabled: bool


@router.post("/servers/{server_id}/toggle")
async def toggle_global(server_id: str, body: ToggleBody, _: str = Depends(require_bearer)) -> dict:
    await db.execute(
        "UPDATE mcp_servers SET enabled_global=?, updated_at=? WHERE id=?",
        (1 if body.enabled else 0, utcnow(), server_id),
    )
    if not body.enabled:
        await mcp_manager.stop_server(server_id)
    return {"ok": True}


@router.get("/chats/{chat_id}")
async def chat_mcp_state(chat_id: str, _: str = Depends(require_bearer)) -> list[dict]:
    servers = await db.fetchall("SELECT * FROM mcp_servers ORDER BY name ASC")
    toggles = {
        r["mcp_server_id"]: r["enabled"]
        for r in await db.fetchall("SELECT * FROM chat_mcp WHERE chat_id=?", (chat_id,))
    }
    out = []
    for s in servers:
        out.append(
            {
                **_out(s).model_dump(),
                "enabled_in_chat": bool(toggles.get(s["id"], 1)),
            }
        )
    return out


@router.put("/chats/{chat_id}/{server_id}")
async def set_chat_mcp(
    chat_id: str, server_id: str, body: ToggleBody, _: str = Depends(require_bearer)
) -> dict:
    await db.execute(
        """
        INSERT INTO chat_mcp (chat_id, mcp_server_id, enabled) VALUES (?, ?, ?)
        ON CONFLICT(chat_id, mcp_server_id) DO UPDATE SET enabled=excluded.enabled
        """,
        (chat_id, server_id, 1 if body.enabled else 0),
    )
    return {"ok": True}
