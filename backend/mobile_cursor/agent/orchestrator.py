from __future__ import annotations

import asyncio
import json
import logging
import uuid
from typing import Any, Awaitable, Callable

from ..db import db, jdumps, utcnow
from ..llm.router import llm_router
from ..mcp.client import mcp_manager
from ..workspace.manager import workspace_manager
from .context import build_system_prompt, load_recent_messages, maybe_compress, maybe_title
from .tools import BUILTIN_TOOLS, execute_tool

logger = logging.getLogger(__name__)
Notify = Callable[[dict], Awaitable[None]]


class AgentOrchestrator:
    def __init__(self) -> None:
        self._tasks: dict[str, asyncio.Task] = {}

    async def start_run(self, chat_id: str, user_text: str, profile_id: str | None, model: str | None, notify: Notify) -> str:
        run_id = str(uuid.uuid4())
        await db.execute(
            """
            INSERT INTO agent_runs (id, chat_id, status, started_at, progress_label)
            VALUES (?, ?, 'running', ?, ?)
            """,
            (run_id, chat_id, utcnow(), "Thinking…"),
        )
        await db.execute(
            "UPDATE chats SET status='running', updated_at=?, last_activity=? WHERE id=?",
            (utcnow(), utcnow(), chat_id),
        )
        task = asyncio.create_task(
            self._run(run_id, chat_id, user_text, profile_id, model, notify),
            name=f"agent-{run_id}",
        )
        self._tasks[run_id] = task
        task.add_done_callback(lambda t: self._tasks.pop(run_id, None))
        return run_id

    async def _next_seq(self, chat_id: str) -> int:
        row = await db.fetchone("SELECT COALESCE(MAX(sequence),0) AS m FROM messages WHERE chat_id=?", (chat_id,))
        return int(row["m"] if row else 0) + 1

    async def _add_message(
        self,
        chat_id: str,
        role: str,
        content: str,
        *,
        thinking: str | None = None,
        tool_calls: list | None = None,
        tool_call_id: str | None = None,
        tokens_in: int = 0,
        tokens_out: int = 0,
    ) -> dict:
        mid = str(uuid.uuid4())
        seq = await self._next_seq(chat_id)
        now = utcnow()
        await db.execute(
            """
            INSERT INTO messages
            (id, chat_id, role, content, thinking, tool_calls_json, tool_call_id, tokens_in, tokens_out, created_at, sequence)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                mid,
                chat_id,
                role,
                content,
                thinking,
                jdumps(tool_calls) if tool_calls else None,
                tool_call_id,
                tokens_in,
                tokens_out,
                now,
                seq,
            ),
        )
        return {
            "id": mid,
            "chat_id": chat_id,
            "role": role,
            "content": content,
            "thinking": thinking,
            "tool_calls": tool_calls,
            "tool_call_id": tool_call_id,
            "created_at": now,
            "sequence": seq,
        }

    async def _resolve_model(self, chat: dict, profile_id: str | None, model: str | None) -> tuple[str, str]:
        pid = profile_id or chat.get("profile_id")
        mdl = model or chat.get("model")
        if not pid or not mdl:
            roles = await db.fetchone("SELECT * FROM model_roles WHERE id=1")
            if roles:
                pid = pid or roles.get("primary_profile_id")
                mdl = mdl or roles.get("primary_model")
        if not pid or not mdl:
            # fallback first profile
            prof = await db.fetchone("SELECT * FROM api_profiles ORDER BY is_default DESC, created_at ASC LIMIT 1")
            if not prof:
                raise RuntimeError("No API profile configured. Add a provider in Settings.")
            pid = pid or prof["id"]
            models = json.loads(prof.get("models_json") or "[]")
            mdl = mdl or (models[0] if models else "gpt-4o-mini")
        if profile_id or model:
            await db.execute(
                "UPDATE chats SET profile_id=?, model=?, updated_at=? WHERE id=?",
                (pid, mdl, utcnow(), chat["id"]),
            )
        return pid, mdl

    async def _run(
        self,
        run_id: str,
        chat_id: str,
        user_text: str,
        profile_id: str | None,
        model: str | None,
        notify: Notify,
    ) -> None:
        try:
            chat = await db.fetchone("SELECT * FROM chats WHERE id=?", (chat_id,))
            if not chat:
                raise RuntimeError("Chat not found")
            await workspace_manager.restore(chat_id)
            pid, mdl = await self._resolve_model(chat, profile_id, model)

            user_msg = await self._add_message(chat_id, "user", user_text)
            await notify({"type": "message", "payload": user_msg})
            await notify(
                {
                    "type": "run_started",
                    "payload": {"run_id": run_id, "chat_id": chat_id, "started_at": utcnow(), "status": "running"},
                }
            )

            title = await maybe_title(chat_id, user_text)
            if title:
                await notify({"type": "chat_updated", "payload": {"id": chat_id, "title": title}})

            tools = list(BUILTIN_TOOLS)
            try:
                tools.extend(await mcp_manager.tools_for_chat(chat_id))
            except Exception as exc:
                logger.warning("MCP tools load failed: %s", exc)

            # Agent loop
            for step in range(1, 25):
                await db.execute(
                    "UPDATE agent_runs SET progress_label=? WHERE id=?",
                    (f"Step {step}…", run_id),
                )
                await notify(
                    {
                        "type": "run_progress",
                        "payload": {"run_id": run_id, "chat_id": chat_id, "label": f"Step {step}…", "status": "running"},
                    }
                )

                system = await build_system_prompt(chat_id)
                messages = await load_recent_messages(chat_id)

                assistant_text = ""
                thinking_text = ""
                tool_calls: list[dict] = []

                await notify({"type": "assistant_start", "payload": {"run_id": run_id, "chat_id": chat_id}})
                async for chunk in llm_router.stream(
                    profile_id=pid,
                    model=mdl,
                    messages=messages,
                    tools=tools,
                    system=system,
                ):
                    if chunk.kind == "text" and chunk.text:
                        assistant_text += chunk.text
                        await notify(
                            {
                                "type": "assistant_delta",
                                "payload": {"run_id": run_id, "chat_id": chat_id, "text": chunk.text},
                            }
                        )
                    elif chunk.kind == "thinking" and chunk.thinking:
                        thinking_text += chunk.thinking
                        await notify(
                            {
                                "type": "thinking_delta",
                                "payload": {"run_id": run_id, "chat_id": chat_id, "text": chunk.thinking},
                            }
                        )
                    elif chunk.kind == "tool_calls":
                        tool_calls = chunk.tool_calls
                    elif chunk.kind == "error":
                        raise RuntimeError(chunk.text)

                asst = await self._add_message(
                    chat_id,
                    "assistant",
                    assistant_text,
                    thinking=thinking_text or None,
                    tool_calls=tool_calls or None,
                )
                await notify({"type": "message", "payload": asst})

                if not tool_calls:
                    break

                for tc in tool_calls:
                    name = tc.get("name", "")
                    try:
                        args = json.loads(tc.get("arguments") or "{}")
                    except json.JSONDecodeError:
                        args = {}
                    await notify(
                        {
                            "type": "tool_start",
                            "payload": {
                                "run_id": run_id,
                                "chat_id": chat_id,
                                "tool": name,
                                "arguments": args,
                                "id": tc.get("id"),
                            },
                        }
                    )
                    result = await execute_tool(chat_id, name, args, notify=notify)
                    tool_msg = await self._add_message(
                        chat_id,
                        "tool",
                        result,
                        tool_call_id=tc.get("id"),
                    )
                    # Also store as role tool for OpenAI; for Anthropic converter uses tool_call_id
                    await notify(
                        {
                            "type": "tool_result",
                            "payload": {
                                "run_id": run_id,
                                "chat_id": chat_id,
                                "tool": name,
                                "result": result[:8000],
                                "message": tool_msg,
                            },
                        }
                    )
                    if name == "git_diff" or name in ("write_file", "edit_file"):
                        diff = await workspace_manager.git_diff(chat_id)
                        if diff:
                            await notify({"type": "git_diff", "payload": {"chat_id": chat_id, "diff": diff}})

            await maybe_compress(chat_id)
            await db.execute(
                """
                UPDATE agent_runs SET status='completed', finished_at=?, progress_label='Done' WHERE id=?
                """,
                (utcnow(), run_id),
            )
            await db.execute(
                "UPDATE chats SET status='active', updated_at=?, last_activity=? WHERE id=?",
                (utcnow(), utcnow(), chat_id),
            )
            await notify(
                {
                    "type": "run_finished",
                    "payload": {
                        "run_id": run_id,
                        "chat_id": chat_id,
                        "status": "completed",
                        "finished_at": utcnow(),
                    },
                }
            )
        except Exception as exc:
            logger.exception("Agent run failed")
            await db.execute(
                """
                UPDATE agent_runs SET status='failed', finished_at=?, progress_label='Failed', error=? WHERE id=?
                """,
                (utcnow(), str(exc), run_id),
            )
            await db.execute(
                "UPDATE chats SET status='error', last_error=?, updated_at=? WHERE id=?",
                (str(exc), utcnow(), chat_id),
            )
            await notify(
                {
                    "type": "run_finished",
                    "payload": {
                        "run_id": run_id,
                        "chat_id": chat_id,
                        "status": "failed",
                        "error": str(exc),
                        "finished_at": utcnow(),
                    },
                }
            )


agent_orchestrator = AgentOrchestrator()
