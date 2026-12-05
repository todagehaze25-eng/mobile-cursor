from __future__ import annotations

import os
import platform
import shutil
import uuid

import psutil
from fastapi import APIRouter, Depends

from ..auth import require_bearer
from ..db import db, utcnow
from ..models import PushDeviceRegister
from .. import __version__

router = APIRouter(tags=["system"])


@router.get("/health")
async def health(_: str = Depends(require_bearer)) -> dict:
    return {"ok": True, "version": __version__, "time": utcnow()}


@router.get("/resources")
async def resources(_: str = Depends(require_bearer)) -> dict:
    vm = psutil.virtual_memory()
    swap = psutil.swap_memory()
    disk = shutil.disk_usage("/")
    return {
        "cpu_percent": psutil.cpu_percent(interval=0.2),
        "cpu_count": psutil.cpu_count(),
        "ram": {
            "total": vm.total,
            "available": vm.available,
            "used": vm.used,
            "percent": vm.percent,
        },
        "swap": {
            "total": swap.total,
            "used": swap.used,
            "percent": swap.percent,
        },
        "disk": {
            "total": disk.total,
            "used": disk.used,
            "free": disk.free,
            "percent": round(disk.used / disk.total * 100, 1) if disk.total else 0,
        },
        "hostname": platform.node(),
        "platform": platform.platform(),
        "uptime_seconds": int(psutil.boot_time() and (__import__("time").time() - psutil.boot_time())),
        "loadavg": os.getloadavg() if hasattr(os, "getloadavg") else None,
    }


@router.post("/push-devices")
async def register_push(body: PushDeviceRegister, _: str = Depends(require_bearer)) -> dict:
    existing = await db.fetchone("SELECT id FROM push_devices WHERE apns_token=?", (body.apns_token,))
    now = utcnow()
    if existing:
        await db.execute(
            "UPDATE push_devices SET updated_at=?, platform=? WHERE id=?",
            (now, body.platform, existing["id"]),
        )
        return {"id": existing["id"], "updated": True}
    did = str(uuid.uuid4())
    await db.execute(
        "INSERT INTO push_devices (id, apns_token, platform, created_at, updated_at) VALUES (?, ?, ?, ?, ?)",
        (did, body.apns_token, body.platform, now, now),
    )
    return {"id": did, "updated": False}


@router.get("/runs/active")
async def active_runs(_: str = Depends(require_bearer)) -> list[dict]:
    return await db.fetchall(
        """
        SELECT r.*, c.title AS chat_title FROM agent_runs r
        JOIN chats c ON c.id = r.chat_id
        WHERE r.status='running'
        ORDER BY r.started_at DESC
        """
    )
