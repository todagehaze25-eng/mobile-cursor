from __future__ import annotations

import json
import uuid
from typing import Any

from ..config import get_settings
from ..db import db, jdumps, jloads, utcnow
from ..llm.router import llm_router
from ..workspace.manager import workspace_manager

SYSTEM_BASE = """You are Mobile Cursor, an autonomous coding agent running on a remote Ubuntu VPS.
You can read/write files, run shell commands, use git, execute tests, and call MCP tools.
Work inside the provided workspace. Prefer small, correct edits.
For destructive operations the system will ask the user for approval.
Respond in the user's language when they write in that language.
When finished with a meaningful task, summarize what changed and how to verify.
"""


async def latest_summary(chat_id: str) -> dict | None:
    return await db.fetchone(
        """
        SELECT * FROM context_summaries
        WHERE chat_id=? ORDER BY covered_until_seq DESC LIMIT 1
        """,
        (chat_id,),
    )


async def build_system_prompt(chat_id: str) -> str:
    settings = get_settings()
    parts = [SYSTEM_BASE]
    summary = await latest_summary(chat_id)
    if summary:
        parts.append("## Compressed dialogue & project state\n" + summary["summary_md"])
        for key, title in [
            ("files_touched", "Files touched"),
            ("decisions", "Decisions"),
            ("open_bugs", "Open bugs"),
            ("test_results", "Test results"),
            ("next_steps", "Next steps"),
        ]:
            items = jloads(summary.get(key), []) or []
            if items:
                parts.append(f"### {title}\n" + "\n".join(f"- {x}" for x in items))
    try:
        tree = workspace_manager.list_tree(chat_id, max_depth=3, max_entries=200)
        if tree:
            lines = []
            for e in tree[:200]:
                prefix = "📁 " if e["is_dir"] else "📄 "
                lines.append(prefix + e["path"])
            parts.append("## Workspace file tree\n" + "\n".join(lines))
    except Exception:
        pass
    parts.append(f"(Keep recent messages: last {settings.context_keep_recent})")
    return "\n\n".join(parts)


async def load_recent_messages(chat_id: str) -> list[dict[str, Any]]:
    settings = get_settings()
    summary = await latest_summary(chat_id)
    after_seq = summary["covered_until_seq"] if summary else 0
    rows = await db.fetchall(
        """
        SELECT * FROM messages
        WHERE chat_id=? AND sequence > ? AND role IN ('user','assistant','tool','system')
        ORDER BY sequence ASC
        """,
        (chat_id, after_seq),
    )
    # Also keep a hard window of last N if still huge
    if len(rows) > settings.context_keep_recent * 3:
        rows = rows[-(settings.context_keep_recent * 3) :]
    messages: list[dict[str, Any]] = []
    for r in rows:
        msg: dict[str, Any] = {"role": r["role"], "content": r["content"]}
        if r.get("tool_call_id"):
            msg["tool_call_id"] = r["tool_call_id"]
        if r.get("tool_calls_json"):
            msg["tool_calls"] = jloads(r["tool_calls_json"], [])
        messages.append(msg)
    return messages


COMPRESS_PROMPT = """Compress the following chat history into a structured project-state summary in Markdown.
Include sections:
1. Essence of the dialogue
2. Architecture decisions
3. Files changed
4. Current bugs / blockers
5. Test results
6. Next steps

Return JSON with keys: summary_md, files_touched, decisions, open_bugs, test_results, next_steps
(arrays of strings for all except summary_md).
"""


async def maybe_compress(chat_id: str) -> None:
    settings = get_settings()
    roles = await db.fetchone("SELECT * FROM model_roles WHERE id=1")
    if not roles or not roles.get("background_profile_id") or not roles.get("background_model"):
        return
    count_row = await db.fetchone("SELECT COUNT(*) AS c, MAX(sequence) AS mx FROM messages WHERE chat_id=?", (chat_id,))
    if not count_row or (count_row["c"] or 0) < settings.context_compress_threshold:
        return
    summary = await latest_summary(chat_id)
    covered = summary["covered_until_seq"] if summary else 0
    # Compress everything except last N
    keep = settings.context_keep_recent
    max_seq = count_row["mx"] or 0
    target_until = max(0, max_seq - keep)
    if target_until <= covered:
        return
    rows = await db.fetchall(
        """
        SELECT role, content, thinking, sequence FROM messages
        WHERE chat_id=? AND sequence > ? AND sequence <= ?
        ORDER BY sequence ASC
        """,
        (chat_id, covered, target_until),
    )
    if len(rows) < 6:
        return
    transcript = "\n".join(f"{r['role'].upper()}: {r['content'][:2000]}" for r in rows)
    try:
        resp = await llm_router.complete(
            profile_id=roles["background_profile_id"],
            model=roles["background_model"],
            messages=[
                {"role": "system", "content": COMPRESS_PROMPT},
                {"role": "user", "content": transcript[:60000]},
            ],
            temperature=0.1,
        )
        text = resp.content.strip()
        if text.startswith("```"):
            text = text.strip("`")
            if text.startswith("json"):
                text = text[4:].strip()
        data = json.loads(text)
    except Exception:
        # Soft fallback summary
        data = {
            "summary_md": transcript[:4000],
            "files_touched": [],
            "decisions": [],
            "open_bugs": [],
            "test_results": [],
            "next_steps": [],
        }
    await db.execute(
        """
        INSERT INTO context_summaries
        (id, chat_id, summary_md, covered_until_seq, files_touched, decisions, open_bugs, test_results, next_steps, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            str(uuid.uuid4()),
            chat_id,
            data.get("summary_md") or "",
            target_until,
            jdumps(data.get("files_touched") or []),
            jdumps(data.get("decisions") or []),
            jdumps(data.get("open_bugs") or []),
            jdumps(data.get("test_results") or []),
            jdumps(data.get("next_steps") or []),
            utcnow(),
        ),
    )


async def maybe_title(chat_id: str, user_text: str) -> str | None:
    chat = await db.fetchone("SELECT title FROM chats WHERE id=?", (chat_id,))
    if not chat or chat["title"] not in ("New Chat", "", None):
        return None
    roles = await db.fetchone("SELECT * FROM model_roles WHERE id=1")
    title = user_text.strip().split("\n")[0][:60]
    if roles and roles.get("background_profile_id") and roles.get("background_model"):
        try:
            resp = await llm_router.complete(
                profile_id=roles["background_profile_id"],
                model=roles["background_model"],
                messages=[
                    {
                        "role": "user",
                        "content": f"Generate a short chat title (max 6 words, no quotes) for: {user_text[:500]}",
                    }
                ],
                temperature=0.3,
            )
            title = (resp.content or title).strip().strip('"').split("\n")[0][:80]
        except Exception:
            pass
    await db.execute(
        "UPDATE chats SET title=?, updated_at=? WHERE id=?",
        (title, utcnow(), chat_id),
    )
    return title
