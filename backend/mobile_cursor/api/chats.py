from __future__ import annotations

import uuid

from fastapi import APIRouter, Depends, HTTPException

from ..agent.orchestrator import agent_orchestrator
from ..auth import require_bearer
from ..db import db, jloads, utcnow
from ..models import ChatCreate, ChatMessageRequest, ChatOut, ChatUpdate, MessageOut
from ..workspace.manager import workspace_manager
from ..ws.manager import ws_manager

router = APIRouter(prefix="/chats", tags=["chats"])


def _chat_out(row: dict) -> ChatOut:
    return ChatOut(**{k: row.get(k) for k in ChatOut.model_fields.keys()})


@router.get("", response_model=list[ChatOut])
async def list_chats(_: str = Depends(require_bearer)) -> list[ChatOut]:
    rows = await db.fetchall("SELECT * FROM chats ORDER BY last_activity DESC")
    return [_chat_out(r) for r in rows]


@router.post("", response_model=ChatOut)
async def create_chat(body: ChatCreate, _: str = Depends(require_bearer)) -> ChatOut:
    chat_id = str(uuid.uuid4())
    now = utcnow()
    path = await workspace_manager.create(chat_id)
    profile_id = body.profile_id
    model = body.model
    if not profile_id:
        roles = await db.fetchone("SELECT * FROM model_roles WHERE id=1")
        if roles:
            profile_id = roles.get("primary_profile_id")
            model = model or roles.get("primary_model")
    await db.execute(
        """
        INSERT INTO chats
        (id, title, status, workspace_path, profile_id, model, git_remote, tmux_session, created_at, updated_at, last_activity)
        VALUES (?, ?, 'active', ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            chat_id,
            body.title,
            str(path),
            profile_id,
            model,
            body.git_remote,
            f"mc-{chat_id[:20]}",
            now,
            now,
            now,
        ),
    )
    if body.clone and body.git_remote:
        await workspace_manager.clone_repo(chat_id, body.git_remote)
    row = await db.fetchone("SELECT * FROM chats WHERE id=?", (chat_id,))
    assert row
    return _chat_out(row)


@router.get("/{chat_id}", response_model=ChatOut)
async def get_chat(chat_id: str, _: str = Depends(require_bearer)) -> ChatOut:
    row = await db.fetchone("SELECT * FROM chats WHERE id=?", (chat_id,))
    if not row:
        raise HTTPException(404, "Chat not found")
    await workspace_manager.restore(chat_id, jloads(row.get("env_json"), {}) or {})
    return _chat_out(row)


@router.patch("/{chat_id}", response_model=ChatOut)
async def update_chat(chat_id: str, body: ChatUpdate, _: str = Depends(require_bearer)) -> ChatOut:
    row = await db.fetchone("SELECT * FROM chats WHERE id=?", (chat_id,))
    if not row:
        raise HTTPException(404, "Chat not found")
    data = body.model_dump(exclude_unset=True)
    fields, params = [], []
    for k, v in data.items():
        fields.append(f"{k}=?")
        params.append(v.value if hasattr(v, "value") else v)
    fields.append("updated_at=?")
    params.append(utcnow())
    params.append(chat_id)
    await db.execute(f"UPDATE chats SET {', '.join(fields)} WHERE id=?", params)
    row = await db.fetchone("SELECT * FROM chats WHERE id=?", (chat_id,))
    assert row
    return _chat_out(row)


@router.delete("/{chat_id}")
async def delete_chat(chat_id: str, _: str = Depends(require_bearer)) -> dict:
    await db.execute("DELETE FROM chats WHERE id=?", (chat_id,))
    return {"ok": True}


@router.get("/{chat_id}/messages", response_model=list[MessageOut])
async def list_messages(chat_id: str, _: str = Depends(require_bearer)) -> list[MessageOut]:
    rows = await db.fetchall(
        "SELECT * FROM messages WHERE chat_id=? ORDER BY sequence ASC",
        (chat_id,),
    )
    out = []
    for r in rows:
        out.append(
            MessageOut(
                id=r["id"],
                chat_id=r["chat_id"],
                role=r["role"],
                content=r["content"],
                thinking=r.get("thinking"),
                tool_calls=jloads(r.get("tool_calls_json"), None),
                tool_call_id=r.get("tool_call_id"),
                tokens_in=r.get("tokens_in") or 0,
                tokens_out=r.get("tokens_out") or 0,
                created_at=r["created_at"],
                sequence=r["sequence"],
            )
        )
    return out


@router.post("/{chat_id}/messages")
async def send_message(
    chat_id: str, body: ChatMessageRequest, _: str = Depends(require_bearer)
) -> dict:
    row = await db.fetchone("SELECT * FROM chats WHERE id=?", (chat_id,))
    if not row:
        raise HTTPException(404, "Chat not found")

    async def notify(event: dict) -> None:
        await ws_manager.broadcast(event)

    run_id = await agent_orchestrator.start_run(
        chat_id, body.content, body.profile_id, body.model, notify
    )
    return {"run_id": run_id, "accepted": True}
