from __future__ import annotations

import uuid

from fastapi import APIRouter, Depends, HTTPException

from ..auth import require_bearer
from ..crypto import encrypt_secret
from ..db import db, jdumps, jloads, utcnow
from ..llm.router import llm_router
from ..models import ApiProfileCreate, ApiProfileOut, ApiProfileUpdate, ModelRolesUpdate

router = APIRouter(prefix="/providers", tags=["providers"])


def _out(row: dict) -> ApiProfileOut:
    return ApiProfileOut(
        id=row["id"],
        name=row["name"],
        protocol=row["protocol"],
        base_url=row["base_url"],
        has_api_key=bool(row.get("api_key_enc")),
        custom_headers=jloads(row.get("custom_headers"), {}) or {},
        models=jloads(row.get("models_json"), []) or [],
        is_default=bool(row.get("is_default")),
        created_at=row["created_at"],
        updated_at=row["updated_at"],
    )


@router.get("", response_model=list[ApiProfileOut])
async def list_profiles(_: str = Depends(require_bearer)) -> list[ApiProfileOut]:
    rows = await db.fetchall("SELECT * FROM api_profiles ORDER BY is_default DESC, name ASC")
    return [_out(r) for r in rows]


@router.post("", response_model=ApiProfileOut)
async def create_profile(body: ApiProfileCreate, _: str = Depends(require_bearer)) -> ApiProfileOut:
    pid = str(uuid.uuid4())
    now = utcnow()
    if body.is_default:
        await db.execute("UPDATE api_profiles SET is_default=0")
    await db.execute(
        """
        INSERT INTO api_profiles
        (id, name, protocol, base_url, api_key_enc, custom_headers, models_json, is_default, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, '[]', ?, ?, ?)
        """,
        (
            pid,
            body.name,
            body.protocol.value,
            body.base_url,
            encrypt_secret(body.api_key),
            jdumps(body.custom_headers),
            1 if body.is_default else 0,
            now,
            now,
        ),
    )
    row = await db.fetchone("SELECT * FROM api_profiles WHERE id=?", (pid,))
    assert row
    return _out(row)


@router.patch("/{profile_id}", response_model=ApiProfileOut)
async def update_profile(
    profile_id: str, body: ApiProfileUpdate, _: str = Depends(require_bearer)
) -> ApiProfileOut:
    row = await db.fetchone("SELECT * FROM api_profiles WHERE id=?", (profile_id,))
    if not row:
        raise HTTPException(404, "Profile not found")
    fields = []
    params: list = []
    data = body.model_dump(exclude_unset=True)
    if data.get("is_default"):
        await db.execute("UPDATE api_profiles SET is_default=0")
    mapping = {
        "name": "name",
        "protocol": "protocol",
        "base_url": "base_url",
        "custom_headers": "custom_headers",
        "is_default": "is_default",
        "models_json": "models_json",
    }
    for k, col in mapping.items():
        if k not in data:
            continue
        val = data[k]
        if k == "protocol":
            val = val.value if hasattr(val, "value") else val
        if k in ("custom_headers", "models_json"):
            val = jdumps(val)
        if k == "is_default":
            val = 1 if val else 0
        fields.append(f"{col}=?")
        params.append(val)
    if "api_key" in data and data["api_key"] is not None:
        fields.append("api_key_enc=?")
        params.append(encrypt_secret(data["api_key"]))
    fields.append("updated_at=?")
    params.append(utcnow())
    params.append(profile_id)
    await db.execute(f"UPDATE api_profiles SET {', '.join(fields)} WHERE id=?", params)
    row = await db.fetchone("SELECT * FROM api_profiles WHERE id=?", (profile_id,))
    assert row
    return _out(row)


@router.delete("/{profile_id}")
async def delete_profile(profile_id: str, _: str = Depends(require_bearer)) -> dict:
    await db.execute("DELETE FROM api_profiles WHERE id=?", (profile_id,))
    return {"ok": True}


@router.post("/{profile_id}/refresh-models")
async def refresh_models(profile_id: str, _: str = Depends(require_bearer)) -> dict:
    try:
        models = await llm_router.list_models(profile_id)
    except Exception as exc:
        raise HTTPException(400, f"Failed to list models: {exc}") from exc
    await db.execute(
        "UPDATE api_profiles SET models_json=?, updated_at=? WHERE id=?",
        (jdumps(models), utcnow(), profile_id),
    )
    return {"models": models}


@router.get("/roles/current")
async def get_roles(_: str = Depends(require_bearer)) -> dict:
    row = await db.fetchone("SELECT * FROM model_roles WHERE id=1")
    return row or {}


@router.put("/roles/current")
async def set_roles(body: ModelRolesUpdate, _: str = Depends(require_bearer)) -> dict:
    await db.execute(
        """
        UPDATE model_roles SET
          primary_profile_id=COALESCE(?, primary_profile_id),
          primary_model=COALESCE(?, primary_model),
          background_profile_id=COALESCE(?, background_profile_id),
          background_model=COALESCE(?, background_model),
          updated_at=?
        WHERE id=1
        """,
        (
            body.primary_profile_id,
            body.primary_model,
            body.background_profile_id,
            body.background_model,
            utcnow(),
        ),
    )
    row = await db.fetchone("SELECT * FROM model_roles WHERE id=1")
    return row or {}
