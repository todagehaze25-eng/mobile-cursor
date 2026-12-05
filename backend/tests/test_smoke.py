import asyncio
import os
import sys
from pathlib import Path

os.environ["MOBILE_CURSOR_DEV"] = "1"
os.environ["BEARER_TOKEN"] = "test-token"
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from fastapi.testclient import TestClient
from mobile_cursor.main import app
from mobile_cursor.db import db


def test_health_and_chat_flow():
    async def prepare():
        await db.connect()

    asyncio.get_event_loop().run_until_complete(prepare())
    client = TestClient(app)
    headers = {"Authorization": "Bearer test-token"}

    r = client.get("/api/health", headers=headers)
    assert r.status_code == 200, r.text
    assert r.json()["ok"] is True

    r = client.post(
        "/api/providers",
        headers=headers,
        json={
            "name": "Local OpenAI",
            "protocol": "openai_compat",
            "base_url": "https://example.com/v1",
            "api_key": "sk-test",
            "custom_headers": {},
            "is_default": True,
        },
    )
    assert r.status_code == 200, r.text
    profile = r.json()
    assert profile["name"] == "Local OpenAI"

    r = client.put(
        "/api/providers/roles/current",
        headers=headers,
        json={
            "primary_profile_id": profile["id"],
            "primary_model": "gpt-4o-mini",
            "background_profile_id": profile["id"],
            "background_model": "gpt-4o-mini",
        },
    )
    assert r.status_code == 200, r.text

    r = client.post("/api/chats", headers=headers, json={"title": "Smoke"})
    assert r.status_code == 200, r.text
    chat = r.json()
    assert chat["title"] == "Smoke"

    r = client.get("/api/mcp/presets", headers=headers)
    assert r.status_code == 200
    assert len(r.json()) >= 5

    r = client.get("/api/resources", headers=headers)
    assert r.status_code == 200
    assert "cpu_percent" in r.json()


if __name__ == "__main__":
    test_health_and_chat_flow()
    print("SMOKE OK")
