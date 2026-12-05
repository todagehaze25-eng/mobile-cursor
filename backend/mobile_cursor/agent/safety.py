from __future__ import annotations

import re
import uuid
from typing import Awaitable, Callable

from ..db import db, utcnow

DANGEROUS_PATTERNS = [
    (r"\brm\s+(-[a-zA-Z]*f[a-zA-Z]*|--force).*\s+/", "Recursive force delete near root"),
    (r"\brm\s+-rf\b", "Force recursive delete"),
    (r"\bgit\s+push\s+[^\n]*--force\b", "Force push"),
    (r"\bgit\s+push\s+-f\b", "Force push"),
    (r"\bdrop\s+(table|database)\b", "Destructive SQL"),
    (r"\bmkfs\b", "Filesystem format"),
    (r"\bdd\s+if=", "Raw disk write"),
    (r":\(\)\s*\{\s*:\|:\s*&\s*\};:", "Fork bomb"),
    (r"\bshutdown\b|\breboot\b|\bpoweroff\b", "System power control"),
    (r"\bkubectl\s+delete\b", "K8s delete"),
    (r"\bterraform\s+destroy\b", "Terraform destroy"),
    (r"\bdeploy\b.*prod|\bproduction\b.*deploy", "Production deploy"),
    (r"\bcurl\b.*\|\s*(ba)?sh\b", "Pipe remote script to shell"),
]


def classify_risk(command: str) -> tuple[bool, str]:
    for pattern, reason in DANGEROUS_PATTERNS:
        if re.search(pattern, command, flags=re.IGNORECASE):
            return True, reason
    return False, ""


async def request_approval(chat_id: str, command: str, reason: str) -> str:
    approval_id = str(uuid.uuid4())
    await db.execute(
        """
        INSERT INTO approvals (id, chat_id, command, reason, risk_level, status, created_at)
        VALUES (?, ?, ?, ?, 'high', 'pending', ?)
        """,
        (approval_id, chat_id, command, reason, utcnow()),
    )
    return approval_id


async def wait_for_approval(
    approval_id: str,
    notify: Callable[[dict], Awaitable[None]] | None = None,
    timeout: float = 600.0,
) -> bool:
    import asyncio

    if notify:
        row = await db.fetchone("SELECT * FROM approvals WHERE id=?", (approval_id,))
        await notify({"type": "approval_required", "payload": row or {"id": approval_id}})

    loop = asyncio.get_event_loop()
    deadline = loop.time() + timeout
    while loop.time() < deadline:
        row = await db.fetchone("SELECT status FROM approvals WHERE id=?", (approval_id,))
        if not row:
            return False
        if row["status"] == "approved":
            return True
        if row["status"] in ("rejected", "expired"):
            return False
        await asyncio.sleep(0.5)
    await db.execute(
        "UPDATE approvals SET status='expired', resolved_at=? WHERE id=? AND status='pending'",
        (utcnow(), approval_id),
    )
    return False
