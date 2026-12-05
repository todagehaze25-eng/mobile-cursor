from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel

from ..auth import require_bearer
from ..models import ShellRequest
from ..workspace.manager import workspace_manager

router = APIRouter(prefix="/workspace", tags=["workspace"])


@router.get("/{chat_id}/tree")
async def file_tree(chat_id: str, _: str = Depends(require_bearer)) -> dict:
    return {"entries": workspace_manager.list_tree(chat_id)}


@router.get("/{chat_id}/file")
async def read_file(chat_id: str, path: str, _: str = Depends(require_bearer)) -> dict:
    try:
        content = workspace_manager.read_file(chat_id, path)
    except FileNotFoundError:
        raise HTTPException(404, "File not found") from None
    except PermissionError as exc:
        raise HTTPException(400, str(exc)) from exc
    return {"path": path, "content": content}


class WriteBody(BaseModel):
    path: str
    content: str


@router.put("/{chat_id}/file")
async def write_file(chat_id: str, body: WriteBody, _: str = Depends(require_bearer)) -> dict:
    try:
        workspace_manager.write_file(chat_id, body.path, body.content)
    except PermissionError as exc:
        raise HTTPException(400, str(exc)) from exc
    return {"ok": True, "path": body.path}


@router.get("/{chat_id}/diff")
async def git_diff(chat_id: str, _: str = Depends(require_bearer)) -> dict:
    diff = await workspace_manager.git_diff(chat_id)
    return {"diff": diff}


@router.post("/{chat_id}/shell")
async def shell(chat_id: str, body: ShellRequest, _: str = Depends(require_bearer)) -> dict:
    from ..agent.safety import classify_risk, request_approval, wait_for_approval
    from ..ws.manager import ws_manager

    dangerous, reason = classify_risk(body.command)
    if dangerous:
        approval_id = await request_approval(chat_id, body.command, reason)

        async def notify(event: dict) -> None:
            await ws_manager.broadcast(event)

        ok = await wait_for_approval(approval_id, notify=notify)
        if not ok:
            return {"exit_code": 1, "stdout": "", "stderr": "Rejected by user", "approved": False}
    result = await workspace_manager.run_shell(chat_id, body.command, timeout=body.timeout)
    return {
        "exit_code": result.exit_code,
        "stdout": result.stdout,
        "stderr": result.stderr,
        "approved": True,
    }
