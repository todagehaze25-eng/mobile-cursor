from __future__ import annotations

import json
from typing import Any, AsyncIterator

import httpx

from .tools import to_anthropic_tools, to_gemini_tools, to_openai_tools, unify_tool_calls


class UnifiedChunk:
    def __init__(
        self,
        kind: str,
        text: str = "",
        thinking: str = "",
        tool_calls: list[dict] | None = None,
        usage: dict | None = None,
    ) -> None:
        self.kind = kind  # text | thinking | tool_calls | usage | done | error
        self.text = text
        self.thinking = thinking
        self.tool_calls = tool_calls or []
        self.usage = usage or {}


class UnifiedResponse:
    def __init__(self) -> None:
        self.content = ""
        self.thinking = ""
        self.tool_calls: list[dict] = []
        self.usage: dict = {}


async def stream_openai_compat(
    *,
    base_url: str,
    api_key: str | None,
    headers: dict[str, str],
    model: str,
    messages: list[dict],
    tools: list[dict] | None,
    temperature: float = 0.2,
) -> AsyncIterator[UnifiedChunk]:
    url = base_url.rstrip("/") + "/chat/completions"
    hdrs = {"Content-Type": "application/json", **headers}
    if api_key:
        hdrs.setdefault("Authorization", f"Bearer {api_key}")
    body: dict[str, Any] = {
        "model": model,
        "messages": messages,
        "stream": True,
        "temperature": temperature,
    }
    if tools:
        body["tools"] = to_openai_tools(tools)
        body["tool_choice"] = "auto"

    tool_acc: dict[int, dict] = {}
    async with httpx.AsyncClient(timeout=300.0) as client:
        async with client.stream("POST", url, headers=hdrs, json=body) as resp:
            if resp.status_code >= 400:
                err = await resp.aread()
                yield UnifiedChunk(kind="error", text=err.decode()[:2000])
                return
            async for line in resp.aiter_lines():
                if not line.startswith("data:"):
                    continue
                data = line[5:].strip()
                if data == "[DONE]":
                    break
                try:
                    payload = json.loads(data)
                except json.JSONDecodeError:
                    continue
                choice = (payload.get("choices") or [{}])[0]
                delta = choice.get("delta") or {}
                if delta.get("content"):
                    yield UnifiedChunk(kind="text", text=delta["content"])
                # some proxies put reasoning in reasoning_content / thinking
                for key in ("reasoning_content", "reasoning", "thinking"):
                    if delta.get(key):
                        yield UnifiedChunk(kind="thinking", thinking=delta[key])
                for tc in delta.get("tool_calls") or []:
                    idx = tc.get("index", 0)
                    slot = tool_acc.setdefault(idx, {"id": "", "function": {"name": "", "arguments": ""}})
                    if tc.get("id"):
                        slot["id"] = tc["id"]
                    fn = tc.get("function") or {}
                    if fn.get("name"):
                        slot["function"]["name"] += fn["name"]
                    if fn.get("arguments"):
                        slot["function"]["arguments"] += fn["arguments"]
                usage = payload.get("usage")
                if usage:
                    yield UnifiedChunk(kind="usage", usage=usage)
    if tool_acc:
        yield UnifiedChunk(kind="tool_calls", tool_calls=unify_tool_calls(list(tool_acc.values())))
    yield UnifiedChunk(kind="done")


async def complete_openai_compat(**kwargs) -> UnifiedResponse:
    result = UnifiedResponse()
    async for chunk in stream_openai_compat(**kwargs):
        if chunk.kind == "text":
            result.content += chunk.text
        elif chunk.kind == "thinking":
            result.thinking += chunk.thinking
        elif chunk.kind == "tool_calls":
            result.tool_calls = chunk.tool_calls
        elif chunk.kind == "usage":
            result.usage = chunk.usage
        elif chunk.kind == "error":
            raise RuntimeError(chunk.text)
    return result


async def stream_anthropic(
    *,
    base_url: str,
    api_key: str | None,
    headers: dict[str, str],
    model: str,
    messages: list[dict],
    tools: list[dict] | None,
    system: str | None = None,
    temperature: float = 0.2,
) -> AsyncIterator[UnifiedChunk]:
    url = base_url.rstrip("/") + "/messages"
    hdrs = {
        "Content-Type": "application/json",
        "anthropic-version": "2023-06-01",
        **headers,
    }
    if api_key:
        hdrs["x-api-key"] = api_key

    # Convert OpenAI-style messages → Anthropic
    anth_msgs: list[dict] = []
    sys_parts: list[str] = []
    if system:
        sys_parts.append(system)
    for m in messages:
        role = m.get("role")
        if role == "system":
            sys_parts.append(m.get("content") or "")
            continue
        content = m.get("content")
        if role == "tool":
            anth_msgs.append(
                {
                    "role": "user",
                    "content": [
                        {
                            "type": "tool_result",
                            "tool_use_id": m.get("tool_call_id"),
                            "content": content or "",
                        }
                    ],
                }
            )
            continue
        if role == "assistant" and m.get("tool_calls"):
            blocks: list[dict] = []
            if content:
                blocks.append({"type": "text", "text": content})
            for tc in unify_tool_calls(m["tool_calls"]):
                try:
                    inp = json.loads(tc["arguments"])
                except Exception:
                    inp = {}
                blocks.append({"type": "tool_use", "id": tc["id"], "name": tc["name"], "input": inp})
            anth_msgs.append({"role": "assistant", "content": blocks})
            continue
        anth_msgs.append({"role": "assistant" if role == "assistant" else "user", "content": content or ""})

    body: dict[str, Any] = {
        "model": model,
        "messages": anth_msgs,
        "max_tokens": 8192,
        "stream": True,
        "temperature": temperature,
    }
    if sys_parts:
        body["system"] = "\n\n".join(sys_parts)
    if tools:
        body["tools"] = to_anthropic_tools(tools)

    tool_blocks: list[dict] = []
    async with httpx.AsyncClient(timeout=300.0) as client:
        async with client.stream("POST", url, headers=hdrs, json=body) as resp:
            if resp.status_code >= 400:
                err = await resp.aread()
                yield UnifiedChunk(kind="error", text=err.decode()[:2000])
                return
            current_tool: dict | None = None
            async for line in resp.aiter_lines():
                if not line.startswith("data:"):
                    continue
                data = line[5:].strip()
                if not data:
                    continue
                try:
                    event = json.loads(data)
                except json.JSONDecodeError:
                    continue
                et = event.get("type")
                if et == "content_block_start":
                    block = event.get("content_block") or {}
                    if block.get("type") == "thinking":
                        pass
                    elif block.get("type") == "tool_use":
                        current_tool = {
                            "id": block.get("id", ""),
                            "name": block.get("name", ""),
                            "input_json": "",
                        }
                elif et == "content_block_delta":
                    delta = event.get("delta") or {}
                    if delta.get("type") == "text_delta":
                        yield UnifiedChunk(kind="text", text=delta.get("text", ""))
                    elif delta.get("type") == "thinking_delta":
                        yield UnifiedChunk(kind="thinking", thinking=delta.get("thinking", ""))
                    elif delta.get("type") == "input_json_delta" and current_tool is not None:
                        current_tool["input_json"] += delta.get("partial_json", "")
                elif et == "content_block_stop" and current_tool is not None:
                    try:
                        inp = json.loads(current_tool["input_json"] or "{}")
                    except Exception:
                        inp = {}
                    tool_blocks.append(
                        {
                            "type": "tool_use",
                            "id": current_tool["id"],
                            "name": current_tool["name"],
                            "input": inp,
                        }
                    )
                    current_tool = None
                elif et == "message_delta":
                    usage = (event.get("usage") or {})
                    if usage:
                        yield UnifiedChunk(kind="usage", usage=usage)
    if tool_blocks:
        yield UnifiedChunk(kind="tool_calls", tool_calls=unify_tool_calls(tool_blocks))
    yield UnifiedChunk(kind="done")


async def stream_gemini(
    *,
    base_url: str,
    api_key: str | None,
    headers: dict[str, str],
    model: str,
    messages: list[dict],
    tools: list[dict] | None,
    temperature: float = 0.2,
) -> AsyncIterator[UnifiedChunk]:
    # Google AI Studio style
    root = base_url.rstrip("/")
    if "generativelanguage.googleapis.com" in root or root.endswith("/v1beta"):
        url = f"{root}/models/{model}:streamGenerateContent"
    else:
        url = f"{root}/v1beta/models/{model}:streamGenerateContent"
    params = {}
    hdrs = {"Content-Type": "application/json", **headers}
    if api_key:
        params["key"] = api_key
        hdrs.setdefault("x-goog-api-key", api_key)

    contents: list[dict] = []
    system_instruction = None
    for m in messages:
        if m.get("role") == "system":
            system_instruction = {"parts": [{"text": m.get("content") or ""}]}
            continue
        role = "model" if m.get("role") == "assistant" else "user"
        contents.append({"role": role, "parts": [{"text": m.get("content") or ""}]})

    body: dict[str, Any] = {
        "contents": contents,
        "generationConfig": {"temperature": temperature},
    }
    if system_instruction:
        body["systemInstruction"] = system_instruction
    if tools:
        body["tools"] = to_gemini_tools(tools)

    async with httpx.AsyncClient(timeout=300.0) as client:
        async with client.stream("POST", url, headers=hdrs, params=params, json=body) as resp:
            if resp.status_code >= 400:
                err = await resp.aread()
                yield UnifiedChunk(kind="error", text=err.decode()[:2000])
                return
            buffer = ""
            async for chunk in resp.aiter_text():
                buffer += chunk
                # streamGenerateContent may return JSON array chunks
                while True:
                    start = buffer.find("{")
                    if start < 0:
                        buffer = ""
                        break
                    # try parse progressive objects
                    depth = 0
                    end = None
                    for i, ch in enumerate(buffer[start:], start):
                        if ch == "{":
                            depth += 1
                        elif ch == "}":
                            depth -= 1
                            if depth == 0:
                                end = i + 1
                                break
                    if end is None:
                        break
                    obj_str = buffer[start:end]
                    buffer = buffer[end:]
                    try:
                        payload = json.loads(obj_str)
                    except json.JSONDecodeError:
                        continue
                    for cand in payload.get("candidates") or []:
                        parts = ((cand.get("content") or {}).get("parts")) or []
                        for part in parts:
                            if "text" in part:
                                yield UnifiedChunk(kind="text", text=part["text"])
                            if "functionCall" in part:
                                fc = part["functionCall"]
                                yield UnifiedChunk(
                                    kind="tool_calls",
                                    tool_calls=[
                                        {
                                            "id": fc.get("name", "call"),
                                            "name": fc.get("name", ""),
                                            "arguments": json.dumps(fc.get("args") or {}),
                                        }
                                    ],
                                )
    yield UnifiedChunk(kind="done")


async def stream_ollama(
    *,
    base_url: str,
    api_key: str | None,
    headers: dict[str, str],
    model: str,
    messages: list[dict],
    tools: list[dict] | None,
    temperature: float = 0.2,
) -> AsyncIterator[UnifiedChunk]:
    url = base_url.rstrip("/") + "/api/chat"
    hdrs = {"Content-Type": "application/json", **headers}
    if api_key:
        hdrs.setdefault("Authorization", f"Bearer {api_key}")
    body: dict[str, Any] = {
        "model": model,
        "messages": [{"role": m["role"], "content": m.get("content") or ""} for m in messages],
        "stream": True,
        "options": {"temperature": temperature},
    }
    if tools:
        body["tools"] = to_openai_tools(tools)

    async with httpx.AsyncClient(timeout=300.0) as client:
        async with client.stream("POST", url, headers=hdrs, json=body) as resp:
            if resp.status_code >= 400:
                err = await resp.aread()
                yield UnifiedChunk(kind="error", text=err.decode()[:2000])
                return
            async for line in resp.aiter_lines():
                if not line.strip():
                    continue
                try:
                    payload = json.loads(line)
                except json.JSONDecodeError:
                    continue
                msg = payload.get("message") or {}
                if msg.get("content"):
                    yield UnifiedChunk(kind="text", text=msg["content"])
                if msg.get("tool_calls"):
                    yield UnifiedChunk(kind="tool_calls", tool_calls=unify_tool_calls(msg["tool_calls"]))
                if payload.get("done"):
                    break
    yield UnifiedChunk(kind="done")


async def list_models_openai(base_url: str, api_key: str | None, headers: dict[str, str]) -> list[str]:
    url = base_url.rstrip("/") + "/models"
    hdrs = {**headers}
    if api_key:
        hdrs.setdefault("Authorization", f"Bearer {api_key}")
    async with httpx.AsyncClient(timeout=60.0) as client:
        resp = await client.get(url, headers=hdrs)
        resp.raise_for_status()
        data = resp.json()
        items = data.get("data") or data.get("models") or []
        names = []
        for it in items:
            if isinstance(it, str):
                names.append(it)
            elif isinstance(it, dict):
                names.append(it.get("id") or it.get("name") or "")
        return [n for n in names if n]


async def list_models_ollama(base_url: str, headers: dict[str, str]) -> list[str]:
    url = base_url.rstrip("/") + "/api/tags"
    async with httpx.AsyncClient(timeout=60.0) as client:
        resp = await client.get(url, headers=headers)
        resp.raise_for_status()
        data = resp.json()
        return [m.get("name") for m in data.get("models") or [] if m.get("name")]


async def list_models_gemini(base_url: str, api_key: str | None, headers: dict[str, str]) -> list[str]:
    root = base_url.rstrip("/")
    if not root.endswith("/v1beta"):
        url = f"{root}/v1beta/models"
    else:
        url = f"{root}/models"
    params = {"key": api_key} if api_key else {}
    async with httpx.AsyncClient(timeout=60.0) as client:
        resp = await client.get(url, headers=headers, params=params)
        resp.raise_for_status()
        data = resp.json()
        names = []
        for m in data.get("models") or []:
            name = m.get("name", "")
            if name.startswith("models/"):
                name = name[len("models/") :]
            if "generateContent" in (m.get("supportedGenerationMethods") or ["generateContent"]):
                names.append(name)
        return names
