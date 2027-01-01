# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Unit tests for agent-shell.sh per-session DISPLAY injection and isolation."""

from __future__ import annotations

import os
import socket
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
AGENT_SHELL = REPO_ROOT / "stick/root/usr/local/lib/dos/agent-shell.sh"


class TestAgentShell(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.spaces = self.root / "spaces"
        self.by_key = self.spaces / "by-key"
        self.x11 = self.root / "x11"
        self.by_key.mkdir(parents=True)
        self.x11.mkdir(parents=True)

        # Create real dummy Unix sockets for :105 and :106
        self.socks: list[socket.socket] = []
        for num in (105, 106):
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.bind(str(self.x11 / f"X{num}"))
            self.socks.append(s)
        (self.by_key / "claude-1").write_text(":105\n", encoding="utf-8")
        (self.by_key / "codex-2").write_text(":106\n", encoding="utf-8")

    def tearDown(self) -> None:
        for s in self.socks:
            s.close()
        self.tmp.cleanup()

    def _run_shell(self, extra_env: dict[str, str]) -> tuple[str, str]:
        env = {
            "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
            "DOS_SPACES_DIR": str(self.spaces),
            "DOS_X11_DIR": str(self.x11),
            **extra_env,
        }
        proc = subprocess.run(
            ["bash", "-c", f'. "{AGENT_SHELL}"; printf "%s|%s" "${{DISPLAY:-}}" "${{DOS_SCREEN:-}}"'],
            env=env,
            capture_output=True,
            text=True,
            check=True,
        )
        disp, screen = proc.stdout.split("|", 1)
        return disp, screen

    def test_claude_and_codex_get_isolated_displays(self) -> None:
        disp, screen = self._run_shell({"DOS_AGENT": "claude", "CLAUDE_CODE_SESSION_ID": "claude-1"})
        self.assertEqual(disp, ":105")
        self.assertEqual(screen, "claude-1 :105")

        disp2, screen2 = self._run_shell({"DOS_AGENT": "codex", "CODEX_THREAD_ID": "codex-2"})
        self.assertEqual(disp2, ":106")
        self.assertEqual(screen2, "codex-2 :106")

    def test_nested_agent_clears_outer_display(self) -> None:
        disp, _ = self._run_shell(
            {
                "DOS_AGENT": "codex",
                "CLAUDE_CODE_SESSION_ID": "claude-1",
                "CODEX_THREAD_ID": "codex-new-no-screen",
                "DISPLAY": ":105",
                "DOS_SCREEN": "claude-1 :105",
            }
        )
        self.assertEqual(disp, "")

    def test_shared_99_display_is_cleared(self) -> None:
        disp, _ = self._run_shell({"DOS_AGENT": "claude", "CLAUDE_CODE_SESSION_ID": "no-screen", "DISPLAY": ":99"})
        self.assertEqual(disp, "")

    def test_symlinked_spaces_dir_rejected(self) -> None:
        link = self.root / "symlink-spaces"
        link.symlink_to(self.spaces)
        disp, _ = self._run_shell(
            {
                "DOS_SPACES_DIR": str(link),
                "DOS_AGENT": "claude",
                "CLAUDE_CODE_SESSION_ID": "claude-1",
            }
        )
        self.assertEqual(disp, "")


if __name__ == "__main__":
    unittest.main()
