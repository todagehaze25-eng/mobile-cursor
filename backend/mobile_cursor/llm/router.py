from __future__ import annotations

from typing import Any, AsyncIterator

from ..crypto import decrypt_secret
from ..db import db, jloads
from .adapters import (
    UnifiedChunk,
    UnifiedResponse,
    complete_openai_compat,
    list_models_gemini,
    list_models_ollama,
    list_models_openai,
    stream_anthropic,
    stream_gemini,
    stream_ollama,
    stream_openai_compat,
)

__all__ = ["LLMRouter", "UnifiedChunk", "UnifiedResponse"]


class LLMRouter:
    async def get_profile(self, profile_id: str) -> dict:
        row = await db.fetchone("SELECT * FROM api_profiles WHERE id=?", (profile_id,))
        if not row:
            raise ValueError(f"Profile not found: {profile_id}")
        return row

    def _creds(self, profile: dict) -> tuple[str | None, dict[str, str]]:
        key = decrypt_secret(profile.get("api_key_enc"))
        headers = jloads(profile.get("custom_headers"), {}) or {}
        return key, headers

    async def stream(
        self,
        *,
        profile_id: str,
        model: str,
        messages: list[dict[str, Any]],
        tools: list[dict] | None = None,
        system: str | None = None,
        temperature: float = 0.2,
    ) -> AsyncIterator[UnifiedChunk]:
        profile = await self.get_profile(profile_id)
        api_key, headers = self._creds(profile)
        protocol = profile["protocol"]
        base_url = profile["base_url"]

        msgs = list(messages)
        if system:
            msgs = [{"role": "system", "content": system}] + [
                m for m in msgs if m.get("role") != "system"
            ]

        if protocol in ("openai_compat", "llamacpp"):
            async for c in stream_openai_compat(
                base_url=base_url,
                api_key=api_key,
                headers=headers,
                model=model,
                messages=msgs,
                tools=tools,
                temperature=temperature,
            ):
                yield c
        elif protocol == "anthropic":
            async for c in stream_anthropic(
                base_url=base_url,
                api_key=api_key,
                headers=headers,
                model=model,
                messages=msgs,
                tools=tools,
                system=system,
                temperature=temperature,
            ):
                yield c
        elif protocol == "gemini":
            async for c in stream_gemini(
                base_url=base_url,
                api_key=api_key,
                headers=headers,
                model=model,
                messages=msgs,
                tools=tools,
                temperature=temperature,
            ):
                yield c
        elif protocol == "ollama":
            async for c in stream_ollama(
                base_url=base_url,
                api_key=api_key,
                headers=headers,
                model=model,
                messages=msgs,
                tools=tools,
                temperature=temperature,
            ):
                yield c
        else:
            yield UnifiedChunk(kind="error", text=f"Unsupported protocol: {protocol}")

    async def complete(
        self,
        *,
        profile_id: str,
        model: str,
        messages: list[dict[str, Any]],
        tools: list[dict] | None = None,
        system: str | None = None,
        temperature: float = 0.2,
    ) -> UnifiedResponse:
        profile = await self.get_profile(profile_id)
        api_key, headers = self._creds(profile)
        protocol = profile["protocol"]
        if protocol in ("openai_compat", "llamacpp"):
            msgs = list(messages)
            if system:
                msgs = [{"role": "system", "content": system}] + msgs
            return await complete_openai_compat(
                base_url=profile["base_url"],
                api_key=api_key,
                headers=headers,
                model=model,
                messages=msgs,
                tools=tools,
                temperature=temperature,
            )
        # fallback: consume stream
        result = UnifiedResponse()
        async for chunk in self.stream(
            profile_id=profile_id,
            model=model,
            messages=messages,
            tools=tools,
            system=system,
            temperature=temperature,
        ):
            if chunk.kind == "text":
                result.content += chunk.text
            elif chunk.kind == "thinking":
                result.thinking += chunk.thinking
            elif chunk.kind == "tool_calls":
                result.tool_calls.extend(chunk.tool_calls)
            elif chunk.kind == "usage":
                result.usage = chunk.usage
            elif chunk.kind == "error":
                raise RuntimeError(chunk.text)
        return result

    async def list_models(self, profile_id: str) -> list[str]:
        profile = await self.get_profile(profile_id)
        api_key, headers = self._creds(profile)
        protocol = profile["protocol"]
        base_url = profile["base_url"]
        if protocol in ("openai_compat", "llamacpp", "anthropic"):
            # Anthropic has no public models list on many proxies; try OpenAI shape
            try:
                return await list_models_openai(base_url, api_key, headers)
            except Exception:
                if protocol == "anthropic":
                    return [
                        "claude-sonnet-4-20250514",
                        "claude-opus-4-20250514",
                        "claude-3-5-haiku-20241022",
                    ]
                raise
        if protocol == "ollama":
            return await list_models_ollama(base_url, headers)
        if protocol == "gemini":
            return await list_models_gemini(base_url, api_key, headers)
        return []


llm_router = LLMRouter()
