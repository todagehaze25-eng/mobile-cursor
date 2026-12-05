from __future__ import annotations

import asyncio
import json
import logging
import os
from typing import Any

import httpx

from ..db import db, jloads

logger = logging.getLogger(__name__)


class MCPServerProcess:
    def __init__(self, server_id: str, command: str, args: list[str], env: dict[str, str]) -> None:
        self.server_id = server_id
        self.command = command
        self.args = args
        self.env = env
        self.proc: asyncio.subprocess.Process | None = None
        self._id = 0
        self._lock = asyncio.Lock()
        self.tools: list[dict] = []

    async def start(self) -> None:
        if self.proc and self.proc.returncode is None:
            return
        env = os.environ.copy()
        env.update(self.env)
        self.proc = await asyncio.create_subprocess_exec(
            self.command,
            *self.args,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            env=env,
        )
        # initialize
        init = await self.request(
            "initialize",
            {
                "protocolVersion": "2024-11-05",
                "capabilities": {},
                "clientInfo": {"name": "mobile-cursor", "version": "1.0.0"},
            },
        )
        await self.notify("notifications/initialized", {})
        tools_resp = await self.request("tools/list", {})
        self.tools = (tools_resp or {}).get("tools") or []
        logger.info("MCP %s started with %d tools", self.server_id, len(self.tools))

    async def stop(self) -> None:
        if self.proc and self.proc.returncode is None:
            self.proc.terminate()
            try:
                await asyncio.wait_for(self.proc.wait(), timeout=5)
            except asyncio.TimeoutError:
                self.proc.kill()
        self.proc = None

    async def notify(self, method: str, params: dict) -> None:
        assert self.proc and self.proc.stdin
        msg = {"jsonrpc": "2.0", "method": method, "params": params}
        self.proc.stdin.write((json.dumps(msg) + "\n").encode())
        await self.proc.stdin.drain()

    async def request(self, method: str, params: dict, timeout: float = 60.0) -> dict | None:
        assert self.proc and self.proc.stdin and self.proc.stdout
        async with self._lock:
            self._id += 1
            req_id = self._id
            msg = {"jsonrpc": "2.0", "id": req_id, "method": method, "params": params}
            self.proc.stdin.write((json.dumps(msg) + "\n").encode())
            await self.proc.stdin.drain()
            deadline = asyncio.get_event_loop().time() + timeout
            while asyncio.get_event_loop().time() < deadline:
                try:
                    line = await asyncio.wait_for(self.proc.stdout.readline(), timeout=1.0)
                except asyncio.TimeoutError:
                    continue
                if not line:
                    break
                try:
                    payload = json.loads(line.decode())
                except json.JSONDecodeError:
                    continue
                if payload.get("id") == req_id:
                    if "error" in payload:
                        raise RuntimeError(payload["error"])
                    return payload.get("result")
            raise TimeoutError(f"MCP request timeout: {method}")

    async def call_tool(self, name: str, arguments: dict) -> Any:
        return await self.request("tools/call", {"name": name, "arguments": arguments})


class MCPSSEClient:
    def __init__(self, server_id: str, url: str, headers: dict[str, str]) -> None:
        self.server_id = server_id
        self.url = url
        self.headers = headers
        self.tools: list[dict] = []
        self._id = 0

    async def start(self) -> None:
        async with httpx.AsyncClient(timeout=60.0) as client:
            # Streamable HTTP / SSE style: POST tools/list if supported, else GET
            try:
                resp = await client.post(
                    self.url.rstrip("/") + "/tools/list",
                    headers={**self.headers, "Content-Type": "application/json"},
                    json={},
                )
                if resp.status_code < 400:
                    data = resp.json()
                    self.tools = data.get("tools") or data.get("result", {}).get("tools") or []
                    return
            except Exception:
                pass
            resp = await client.get(self.url, headers=self.headers)
            if resp.status_code < 400:
                try:
                    data = resp.json()
                    self.tools = data.get("tools") or []
                except Exception:
                    self.tools = []

    async def stop(self) -> None:
        return None

    async def call_tool(self, name: str, arguments: dict) -> Any:
        async with httpx.AsyncClient(timeout=120.0) as client:
            resp = await client.post(
                self.url.rstrip("/") + "/tools/call",
                headers={**self.headers, "Content-Type": "application/json"},
                json={"name": name, "arguments": arguments},
            )
            resp.raise_for_status()
            return resp.json()


class MCPManager:
    def __init__(self) -> None:
        self._clients: dict[str, MCPServerProcess | MCPSSEClient] = {}

    async def start_server(self, row: dict) -> MCPServerProcess | MCPSSEClient:
        sid = row["id"]
        if sid in self._clients:
            return self._clients[sid]
        transport = row["transport"]
        if transport == "stdio":
            client: MCPServerProcess | MCPSSEClient = MCPServerProcess(
                sid,
                row["command"] or "npx",
                jloads(row.get("args_json"), []) or [],
                jloads(row.get("env_json"), {}) or {},
            )
        else:
            client = MCPSSEClient(
                sid,
                row.get("url") or "",
                jloads(row.get("headers_json"), {}) or {},
            )
        try:
            await client.start()
        except Exception as exc:
            logger.exception("Failed to start MCP %s: %s", sid, exc)
            raise
        self._clients[sid] = client
        return client

    async def stop_server(self, server_id: str) -> None:
        client = self._clients.pop(server_id, None)
        if client:
            await client.stop()

    async def tools_for_chat(self, chat_id: str) -> list[dict]:
        rows = await db.fetchall(
            """
            SELECT s.* FROM mcp_servers s
            LEFT JOIN chat_mcp c ON c.mcp_server_id = s.id AND c.chat_id = ?
            WHERE s.enabled_global = 1 AND COALESCE(c.enabled, 1) = 1
            """,
            (chat_id,),
        )
        tools: list[dict] = []
        for row in rows:
            try:
                client = await self.start_server(row)
            except Exception:
                continue
            for t in client.tools:
                name = t.get("name", "")
                tools.append(
                    {
                        "name": f"mcp__{row['id'][:8]}__{name}",
                        "description": f"[MCP:{row['name']}] {t.get('description', '')}",
                        "input_schema": t.get("inputSchema") or t.get("input_schema") or {"type": "object", "properties": {}},
                        "_mcp_server_id": row["id"],
                        "_mcp_tool": name,
                    }
                )
        return tools

    async def call(self, tool_name: str, arguments: dict) -> Any:
        # mcp__{sid8}__{tool}
        parts = tool_name.split("__", 2)
        if len(parts) != 3 or parts[0] != "mcp":
            raise ValueError("Not an MCP tool")
        sid_prefix = parts[1]
        real_name = parts[2]
        # resolve full server id
        for sid, client in self._clients.items():
            if sid.startswith(sid_prefix) or sid[:8] == sid_prefix:
                return await client.call_tool(real_name, arguments)
        # lazy load
        rows = await db.fetchall("SELECT * FROM mcp_servers WHERE enabled_global=1")
        for row in rows:
            if row["id"].startswith(sid_prefix) or row["id"][:8] == sid_prefix:
                client = await self.start_server(row)
                return await client.call_tool(real_name, arguments)
        raise KeyError(f"MCP server not found for tool {tool_name}")


mcp_manager = MCPManager()
