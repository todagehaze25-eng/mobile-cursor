from __future__ import annotations

import base64
import hashlib

from cryptography.fernet import Fernet, InvalidToken

from .config import get_settings


def _fernet() -> Fernet:
    settings = get_settings()
    key = settings.fernet_key.strip()
    if not key:
        # Derive deterministic key from bearer token for first-boot convenience
        digest = hashlib.sha256(settings.bearer_token.encode()).digest()
        key = base64.urlsafe_b64encode(digest).decode()
    return Fernet(key.encode() if isinstance(key, str) else key)


def encrypt_secret(plain: str | None) -> str | None:
    if plain is None or plain == "":
        return plain
    return _fernet().encrypt(plain.encode()).decode()


def decrypt_secret(token: str | None) -> str | None:
    if token is None or token == "":
        return token
    try:
        return _fernet().decrypt(token.encode()).decode()
    except InvalidToken:
        # Already plaintext (migration / local)
        return token
