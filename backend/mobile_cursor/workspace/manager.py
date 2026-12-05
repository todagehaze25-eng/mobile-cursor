from __future__ import annotations

import os
from pathlib import Path

from ..config import get_settings
from .terminal import CommandResult, TerminalSession


class WorkspaceManager:
    def __init__(self) -> None:
        self.settings = get_settings()
        Path(self.settings.workspaces_root).mkdir(parents=True, exist_ok=True)

    def path_for(self, chat_id: str) -> Path:
        return Path(self.settings.workspaces_root) / chat_id

    async def create(self, chat_id: str) -> Path:
        path = self.path_for(chat_id)
        path.mkdir(parents=True, exist_ok=True)
        (path / ".mobile-cursor").mkdir(exist_ok=True)
        readme = path / "README.md"
        if not readme.exists():
            readme.write_text(f"# Workspace {chat_id}\n\nManaged by Mobile Cursor.\n", encoding="utf-8")
        term = TerminalSession(str(path), f"mc-{chat_id[:20]}")
        await term.ensure()
        return path

    async def restore(self, chat_id: str, env_json: dict | None = None) -> Path:
        path = await self.create(chat_id)
        if env_json:
            env_file = path / ".env"
            lines = [f"{k}={v}" for k, v in env_json.items()]
            env_file.write_text("\n".join(lines) + "\n", encoding="utf-8")
        term = TerminalSession(str(path), f"mc-{chat_id[:20]}")
        await term.ensure()
        return path

    async def clone_repo(self, chat_id: str, remote: str, branch: str | None = None) -> CommandResult:
        path = self.path_for(chat_id)
        path.mkdir(parents=True, exist_ok=True)
        term = TerminalSession(str(path.parent), f"mc-clone-{chat_id[:12]}")
        if any(path.iterdir()):
            # already populated — try fetch
            t = TerminalSession(str(path), f"mc-{chat_id[:20]}")
            return await t.run("git fetch --all --prune && git status")
        cmd = f"git clone {remote} {path.name}"
        if branch:
            cmd = f"git clone -b {branch} {remote} {path.name}"
        return await term.run(cmd, timeout=600)

    def list_tree(self, chat_id: str, max_depth: int = 4, max_entries: int = 500) -> list[dict]:
        root = self.path_for(chat_id)
        if not root.exists():
            return []
        entries: list[dict] = []
        skip = {".git", "node_modules", ".venv", "__pycache__", ".mobile-cursor"}

        def walk(current: Path, depth: int) -> None:
            if len(entries) >= max_entries or depth > max_depth:
                return
            try:
                children = sorted(current.iterdir(), key=lambda p: (not p.is_dir(), p.name.lower()))
            except PermissionError:
                return
            for child in children:
                if child.name in skip:
                    continue
                rel = str(child.relative_to(root))
                item = {
                    "path": rel,
                    "name": child.name,
                    "is_dir": child.is_dir(),
                    "size": child.stat().st_size if child.is_file() else 0,
                }
                entries.append(item)
                if child.is_dir():
                    walk(child, depth + 1)

        walk(root, 0)
        return entries

    def read_file(self, chat_id: str, rel_path: str, max_bytes: int = 512_000) -> str:
        root = self.path_for(chat_id).resolve()
        target = (root / rel_path).resolve()
        if not str(target).startswith(str(root)):
            raise PermissionError("Path escapes workspace")
        data = target.read_bytes()
        if len(data) > max_bytes:
            return data[:max_bytes].decode(errors="replace") + "\n… [truncated]"
        return data.decode(errors="replace")

    def write_file(self, chat_id: str, rel_path: str, content: str) -> None:
        root = self.path_for(chat_id).resolve()
        target = (root / rel_path).resolve()
        if not str(target).startswith(str(root)):
            raise PermissionError("Path escapes workspace")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")

    def apply_patch(self, chat_id: str, rel_path: str, old: str, new: str) -> None:
        text = self.read_file(chat_id, rel_path, max_bytes=2_000_000)
        if old not in text:
            raise ValueError("old_string not found in file")
        if text.count(old) > 1:
            raise ValueError("old_string is not unique")
        self.write_file(chat_id, rel_path, text.replace(old, new, 1))

    async def git_diff(self, chat_id: str) -> str:
        term = TerminalSession(str(self.path_for(chat_id)), f"mc-{chat_id[:20]}")
        r = await term.run("git diff --no-color && git diff --cached --no-color")
        return (r.stdout or r.stderr).strip()

    async def run_shell(
        self, chat_id: str, command: str, timeout: int = 120, env: dict | None = None
    ) -> CommandResult:
        path = await self.restore(chat_id)
        term = TerminalSession(str(path), f"mc-{chat_id[:20]}")
        merged = dict(os.environ)
        if env:
            merged.update(env)
        return await term.run(command, timeout=timeout, env=merged)


workspace_manager = WorkspaceManager()
