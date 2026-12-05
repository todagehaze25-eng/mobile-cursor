from __future__ import annotations

from fastapi import Depends, HTTPException, WebSocket, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from .config import get_settings

security = HTTPBearer(auto_error=False)


async def require_bearer(
    creds: HTTPAuthorizationCredentials | None = Depends(security),
) -> str:
    settings = get_settings()
    if creds is None or creds.credentials != settings.bearer_token:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid token")
    return creds.credentials


async def ws_authenticate(websocket: WebSocket) -> bool:
    settings = get_settings()
    token = websocket.query_params.get("token")
    if not token:
        auth = websocket.headers.get("authorization") or websocket.headers.get("Authorization")
        if auth and auth.lower().startswith("bearer "):
            token = auth.split(" ", 1)[1].strip()
    if token != settings.bearer_token:
        await websocket.close(code=4401)
        return False
    return True
