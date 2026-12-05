from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException

from ..auth import require_bearer
from ..db import db, utcnow
from ..models import ApprovalDecision
from ..ws.manager import ws_manager

router = APIRouter(prefix="/approvals", tags=["approvals"])


@router.get("/pending")
async def pending(_: str = Depends(require_bearer)) -> list[dict]:
    return await db.fetchall(
        "SELECT * FROM approvals WHERE status='pending' ORDER BY created_at ASC"
    )


@router.post("/{approval_id}/decide")
async def decide(
    approval_id: str, body: ApprovalDecision, _: str = Depends(require_bearer)
) -> dict:
    if body.decision not in ("approved", "rejected"):
        raise HTTPException(400, "decision must be approved|rejected")
    row = await db.fetchone("SELECT * FROM approvals WHERE id=?", (approval_id,))
    if not row:
        raise HTTPException(404, "Not found")
    if row["status"] != "pending":
        raise HTTPException(400, f"Already {row['status']}")
    await db.execute(
        "UPDATE approvals SET status=?, resolved_at=? WHERE id=?",
        (body.decision, utcnow(), approval_id),
    )
    updated = await db.fetchone("SELECT * FROM approvals WHERE id=?", (approval_id,))
    await ws_manager.broadcast({"type": "approval_resolved", "payload": updated})
    return updated or {}
