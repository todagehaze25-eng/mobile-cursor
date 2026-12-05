from __future__ import annotations

import os
from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    bearer_token: str = "dev-token-change-me"
    fernet_key: str = ""
    app_host: str = "0.0.0.0"
    app_port: int = 8443
    install_root: str = "/opt/mobile-cursor"
    workspaces_root: str = "/opt/ai-workspaces"
    tls_cert: str = "/opt/mobile-cursor/certs/cert.pem"
    tls_key: str = "/opt/mobile-cursor/certs/key.pem"
    db_path: str = "/opt/mobile-cursor/data/mobile_cursor.db"
    log_level: str = "INFO"
    context_keep_recent: int = 12
    context_compress_threshold: int = 24
    disable_tls: bool = False

    @property
    def workspaces(self) -> Path:
        return Path(self.workspaces_root)

    @property
    def data_dir(self) -> Path:
        return Path(self.db_path).parent


@lru_cache
def get_settings() -> Settings:
    # Allow local/dev override without TLS files present
    s = Settings()
    if os.getenv("MOBILE_CURSOR_DEV") == "1":
        s.disable_tls = True
        if s.db_path.startswith("/opt/"):
            local = Path.cwd() / "data" / "mobile_cursor.db"
            local.parent.mkdir(parents=True, exist_ok=True)
            object.__setattr__(s, "db_path", str(local))
            object.__setattr__(s, "workspaces_root", str(Path.cwd() / "workspaces"))
            Path(s.workspaces_root).mkdir(parents=True, exist_ok=True)
    return s
