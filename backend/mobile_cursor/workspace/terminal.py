from __future__ import annotations

import asyncio
import os
import shlex
from dataclasses import dataclass


@dataclass
class CommandResult:
    exit_code: int
    stdout: str
    stderr: str


class TerminalSession:
    """Persistent shell helper backed by tmux when available, else subprocess."""

    def __init__(self, workspace: str, session_name: str) -> None:
        self.workspace = workspace
        self.session_name = session_name[:50]

    async def ensure(self) -> None:
        if await self._has_tmux():
            exists = await self._run_host(
                f"tmux has-session -t {shlex.quote(self.session_name)} 2>/dev/null"
            )
            if exists.exit_code != 0:
                await self._run_host(
                    f"tmux new-session -d -s {shlex.quote(self.session_name)} -c {shlex.quote(self.workspace)}"
                )

    async def _has_tmux(self) -> bool:
        r = await self._run_host("command -v tmux")
        return r.exit_code == 0

    async def _run_host(self, command: str, timeout: int = 60) -> CommandResult:
        proc = await asyncio.create_subprocess_shell(
            command,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            env=os.environ.copy(),
        )
        try:
            out, err = await asyncio.wait_for(proc.communicate(), timeout=timeout)
        except asyncio.TimeoutError:
            proc.kill()
            return CommandResult(124, "", "timeout")
        return CommandResult(proc.returncode or 0, out.decode(errors="replace"), err.decode(errors="replace"))

    async def run(self, command: str, timeout: int = 120, env: dict[str, str] | None = None) -> CommandResult:
        await self.ensure()
        full_env = os.environ.copy()
        if env:
            full_env.update(env)
        # Prefer direct subprocess in workspace for reliable capture
        proc = await asyncio.create_subprocess_shell(
            command,
            cwd=self.workspace,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            env=full_env,
            executable="/bin/bash",
        )
        try:
            out, err = await asyncio.wait_for(proc.communicate(), timeout=timeout)
        except asyncio.TimeoutError:
            proc.kill()
            await proc.wait()
            return CommandResult(124, "", f"Command timed out after {timeout}s")
        return CommandResult(proc.returncode or 0, out.decode(errors="replace"), err.decode(errors="replace"))

    async def send_keys(self, keys: str) -> None:
        if await self._has_tmux():
            await self._run_host(
                f"tmux send-keys -t {shlex.quote(self.session_name)} {shlex.quote(keys)} Enter"
            )
