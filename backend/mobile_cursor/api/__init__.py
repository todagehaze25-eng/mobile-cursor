from fastapi import APIRouter

from .approvals import router as approvals_router
from .chats import router as chats_router
from .mcp_api import router as mcp_router
from .providers import router as providers_router
from .system import router as system_router
from .workspace_api import router as workspace_router

api_router = APIRouter(prefix="/api")
api_router.include_router(system_router)
api_router.include_router(providers_router)
api_router.include_router(chats_router)
api_router.include_router(mcp_router)
api_router.include_router(workspace_router)
api_router.include_router(approvals_router)
