from __future__ import annotations

import json
from typing import Any

from ..mcp.client import mcp_manager
from ..workspace.manager import workspace_manager
from .safety import classify_risk, request_approval, wait_for_approval

BUILTIN_TOOLS: list[dict] = [
    {
        "name": "list_files",
        "description": "List files in the chat workspace tree",
        "input_schema": {
            "type": "object",
            "properties": {
                "max_depth": {"type": "integer", "default": 4},
            },
        },
    },
    {
        "name": "read_file",
        "description": "Read a text file from the workspace",
        "input_schema": {
            "type": "object",
            "properties": {"path": {"type": "string"}},
            "required": ["path"],
        },
    },
    {
        "name": "write_file",
        "description": "Write/create a text file in the workspace",
        "input_schema": {
            "type": "object",
            "properties": {
                "path": {"type": "string"},
                "content": {"type": "string"},
            },
            "required": ["path", "content"],
        },
    },
    {
        "name": "edit_file",
        "description": "Replace an exact unique substring in a file",
        "input_schema": {
            "type": "object",
            "properties": {
                "path": {"type": "string"},
                "old_string": {"type": "string"},
                "new_string": {"type": "string"},
            },
            "required": ["path", "old_string", "new_string"],
        },
    },
    {
        "name": "run_shell",
        "description": "Run a shell command in the workspace (tests, build, git, deploy scripts)",
        "input_schema": {
            "type": "object",
            "properties": {
                "command": {"type": "string"},
                "timeout": {"type": "integer", "default": 120},
            },
            "required": ["command"],
        },
    },
    {
        "name": "git_diff",
        "description": "Show git diff for the workspace",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "clone_repo",
        "description": "Clone a git repository into the workspace",
        "input_schema": {
            "type": "object",
            "properties": {
                "remote": {"type": "string"},
                "branch": {"type": "string"},
            },
            "required": ["remote"],
        },
    },
]


async def execute_tool(
    chat_id: str,
    name: str,
    arguments: dict[str, Any],
    notify=None,
) -> str:
    try:
        if name.startswith("mcp__"):
            result = await mcp_manager.call(name, arguments)
            return json.dumps(result, ensure_ascii=False, default=str)[:50_000]

        if name == "list_files":
            tree = workspace_manager.list_tree(chat_id, max_depth=int(arguments.get("max_depth", 4)))
            return json.dumps(tree, ensure_ascii=False)

        if name == "read_file":
            return workspace_manager.read_file(chat_id, arguments["path"])

        if name == "write_file":
            workspace_manager.write_file(chat_id, arguments["path"], arguments["content"])
            return f"Wrote {arguments['path']}"

        if name == "edit_file":
            workspace_manager.apply_patch(
                chat_id, arguments["path"], arguments["old_string"], arguments["new_string"]
            )
            return f"Edited {arguments['path']}"

        if name == "git_diff":
            return await workspace_manager.git_diff(chat_id) or "(clean)"

        if name == "clone_repo":
            r = await workspace_manager.clone_repo(
                chat_id, arguments["remote"], arguments.get("branch")
            )
            return f"exit={r.exit_code}\n{r.stdout}\n{r.stderr}"

        if name == "run_shell":
            command = arguments["command"]
            dangerous, reason = classify_risk(command)
            if dangerous:
                approval_id = await request_approval(chat_id, command, reason)
                ok = await wait_for_approval(approval_id, notify=notify)
                if not ok:
                    return f"Command rejected by user: {command}"
            r = await workspace_manager.run_shell(
                chat_id, command, timeout=int(arguments.get("timeout", 120))
            )
            out = f"exit={r.exit_code}\nSTDOUT:\n{r.stdout[-20000:]}\nSTDERR:\n{r.stderr[-10000:]}"
            return out

        return f"Unknown tool: {name}"
    except Exception as exc:
        return f"Tool error ({name}): {exc}"
