from __future__ import annotations

from typing import Any


def unify_tool_calls(raw: list[dict[str, Any]] | None) -> list[dict[str, Any]]:
    """Normalize provider-specific tool calls into a single schema."""
    if not raw:
        return []
    out: list[dict[str, Any]] = []
    for item in raw:
        if "function" in item:
            fn = item["function"]
            out.append(
                {
                    "id": item.get("id") or item.get("tool_call_id") or "",
                    "name": fn.get("name", ""),
                    "arguments": fn.get("arguments", "{}")
                    if isinstance(fn.get("arguments"), str)
                    else __import__("json").dumps(fn.get("arguments") or {}),
                }
            )
        elif item.get("type") == "tool_use":
            out.append(
                {
                    "id": item.get("id", ""),
                    "name": item.get("name", ""),
                    "arguments": __import__("json").dumps(item.get("input") or {}),
                }
            )
        elif "name" in item:
            args = item.get("arguments") or item.get("args") or item.get("input") or {}
            if not isinstance(args, str):
                args = __import__("json").dumps(args)
            out.append({"id": item.get("id", ""), "name": item["name"], "arguments": args})
    return out


def to_openai_tools(tools: list[dict[str, Any]]) -> list[dict[str, Any]]:
    result = []
    for t in tools:
        result.append(
            {
                "type": "function",
                "function": {
                    "name": t["name"],
                    "description": t.get("description", ""),
                    "parameters": t.get("input_schema") or t.get("parameters") or {"type": "object", "properties": {}},
                },
            }
        )
    return result


def to_anthropic_tools(tools: list[dict[str, Any]]) -> list[dict[str, Any]]:
    result = []
    for t in tools:
        result.append(
            {
                "name": t["name"],
                "description": t.get("description", ""),
                "input_schema": t.get("input_schema")
                or t.get("parameters")
                or {"type": "object", "properties": {}},
            }
        )
    return result


def to_gemini_tools(tools: list[dict[str, Any]]) -> list[dict[str, Any]]:
    decls = []
    for t in tools:
        schema = t.get("input_schema") or t.get("parameters") or {"type": "object", "properties": {}}
        decls.append(
            {
                "name": t["name"],
                "description": t.get("description", ""),
                "parameters": schema,
            }
        )
    return [{"function_declarations": decls}] if decls else []
