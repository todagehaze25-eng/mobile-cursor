from __future__ import annotations

from enum import Enum
from typing import Any

from pydantic import BaseModel, Field


class ProtocolType(str, Enum):
    openai_compat = "openai_compat"
    anthropic = "anthropic"
    gemini = "gemini"
    ollama = "ollama"
    llamacpp = "llamacpp"


class ChatStatus(str, Enum):
    active = "active"
    sleeping = "sleeping"
    tests_ok = "tests_ok"
    error = "error"
    running = "running"


class ApiProfileCreate(BaseModel):
    name: str
    protocol: ProtocolType
    base_url: str
    api_key: str | None = None
    custom_headers: dict[str, str] = Field(default_factory=dict)
    is_default: bool = False


class ApiProfileUpdate(BaseModel):
    name: str | None = None
    protocol: ProtocolType | None = None
    base_url: str | None = None
    api_key: str | None = None
    custom_headers: dict[str, str] | None = None
    is_default: bool | None = None
    models_json: list[str] | None = None


class ApiProfileOut(BaseModel):
    id: str
    name: str
    protocol: ProtocolType
    base_url: str
    has_api_key: bool
    custom_headers: dict[str, str]
    models: list[str]
    is_default: bool
    created_at: str
    updated_at: str


class ModelRolesUpdate(BaseModel):
    primary_profile_id: str | None = None
    primary_model: str | None = None
    background_profile_id: str | None = None
    background_model: str | None = None


class ChatCreate(BaseModel):
    title: str = "New Chat"
    profile_id: str | None = None
    model: str | None = None
    git_remote: str | None = None
    clone: bool = False


class ChatUpdate(BaseModel):
    title: str | None = None
    profile_id: str | None = None
    model: str | None = None
    status: ChatStatus | None = None


class ChatOut(BaseModel):
    id: str
    title: str
    status: str
    workspace_path: str
    profile_id: str | None
    model: str | None
    git_remote: str | None
    git_branch: str | None
    last_error: str | None
    created_at: str
    updated_at: str
    last_activity: str


class MessageOut(BaseModel):
    id: str
    chat_id: str
    role: str
    content: str
    thinking: str | None = None
    tool_calls: list[dict[str, Any]] | None = None
    tool_call_id: str | None = None
    tokens_in: int = 0
    tokens_out: int = 0
    created_at: str
    sequence: int


class ChatMessageRequest(BaseModel):
    content: str
    profile_id: str | None = None
    model: str | None = None


class MCPServerCreate(BaseModel):
    name: str
    transport: str = "stdio"
    command: str | None = None
    args: list[str] = Field(default_factory=list)
    env: dict[str, str] = Field(default_factory=dict)
    url: str | None = None
    headers: dict[str, str] = Field(default_factory=dict)
    preset_key: str | None = None
    enabled_global: bool = True


class MCPServerOut(BaseModel):
    id: str
    name: str
    transport: str
    command: str | None
    args: list[str]
    env: dict[str, str]
    url: str | None
    headers: dict[str, str]
    preset_key: str | None
    enabled_global: bool
    created_at: str
    updated_at: str


class ApprovalDecision(BaseModel):
    decision: str  # approved | rejected


class ShellRequest(BaseModel):
    command: str
    timeout: int = 120


class PushDeviceRegister(BaseModel):
    apns_token: str
    platform: str = "ios"


class WSEvent(BaseModel):
    type: str
    payload: dict[str, Any] = Field(default_factory=dict)
