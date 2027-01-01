# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Unit tests for DOS desktop_mcp.py JSON-RPC MCP server (including Codex review regressions)."""

from __future__ import annotations

import importlib.machinery
import importlib.util
import json
import sys
import tempfile
import threading
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "stick/root/usr/local/lib/dos"))
import desktop_mcp  # noqa: E402


def load_dos_space():
    loader = importlib.machinery.SourceFileLoader(
        "dos_space_for_mcp", str(REPO_ROOT / "stick/root/usr/local/bin/dos-space")
    )
    spec = importlib.util.spec_from_loader("dos_space_for_mcp", loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestDesktopMCP(unittest.TestCase):
    def setUp(self) -> None:
        self.sess = desktop_mcp.DesktopSession()

    def test_initialize_and_ping(self) -> None:
        init = desktop_mcp.handle_rpc(self.sess, {"jsonrpc": "2.0", "id": 1, "method": "initialize"})
        assert init is not None
        self.assertEqual(init["id"], 1)
        self.assertEqual(init["result"]["serverInfo"]["name"], "dos-desktop")

        pong = desktop_mcp.handle_rpc(self.sess, {"jsonrpc": "2.0", "id": 2, "method": "ping"})
        assert pong is not None
        self.assertEqual(pong["result"], {})

        notif = desktop_mcp.handle_rpc(self.sess, {"jsonrpc": "2.0", "method": "notifications/initialized"})
        self.assertIsNone(notif)

    def test_session_key_matches_agent_shell_precedence(self) -> None:
        """Regression: nested Codex inside Claude must pick CODEX_THREAD_ID, not CLAUDE_CODE_SESSION_ID."""
        env = {
            "DOS_AGENT": "codex",
            "CLAUDE_CODE_SESSION_ID": "claude-outer",
            "CODEX_THREAD_ID": "codex-inner",
        }
        self.assertEqual(desktop_mcp.resolve_session_key(env), "codex-inner")
        env2 = {**env, "DOS_AGENT": "claude"}
        self.assertEqual(desktop_mcp.resolve_session_key(env2), "claude-outer")

    def test_malformed_envelopes_do_not_crash(self) -> None:
        """Regression: non-object JSON, non-dict params, or bad argument types must return clean errors."""
        r1 = desktop_mcp.handle_rpc(self.sess, ["not", "an", "object"])
        assert r1 is not None
        self.assertEqual(r1["error"]["code"], -32600)

        r2 = desktop_mcp.handle_rpc(self.sess, {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": "bad"})
        assert r2 is not None
        self.assertEqual(r2["error"]["code"], -32602)

        r3 = desktop_mcp.handle_rpc(
            self.sess,
            {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "click", "arguments": {"x": "NaN"}}},
        )
        assert r3 is not None
        self.assertTrue(r3["result"]["isError"])

        # Round-2 strict JSON-RPC regressions: bad version, bool id, float coord, out-of-range clicks
        r4 = desktop_mcp.handle_rpc(self.sess, {"jsonrpc": "1.0", "id": 4, "method": "ping"})
        assert r4 is not None
        self.assertEqual(r4["error"]["code"], -32600)

        r5 = desktop_mcp.handle_rpc(self.sess, {"jsonrpc": "2.0", "id": True, "method": "ping"})
        assert r5 is not None
        self.assertEqual(r5["error"]["code"], -32600)

        r6 = desktop_mcp.handle_rpc(
            self.sess,
            {"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "click", "arguments": {"x": 1.5, "y": 2}}},
        )
        assert r6 is not None
        self.assertTrue(r6["result"]["isError"])

        r7 = desktop_mcp.handle_rpc(
            self.sess,
            {"jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": {"name": "click", "arguments": {"x": 10, "y": 20, "clicks": 99}}},
        )
        assert r7 is not None
        self.assertTrue(r7["result"]["isError"])

    def test_stale_space_recovers_after_release(self) -> None:
        """Regression: if a space is released externally, ensure_space() detects stale instance_id and reacquires."""
        ds_mod = load_dos_space()
        with tempfile.TemporaryDirectory() as tmp:
            old_spaces = desktop_mcp.SPACES_DIR
            ds_mod.SPACES_DIR = Path(tmp)
            ds_mod.SOCK_PATH = Path(tmp) / "ctl.sock"
            ds_mod.BY_KEY_DIR = Path(tmp) / "by-key"
            ds_mod.BY_DISP_DIR = Path(tmp) / "by-display"
            desktop_mcp.SPACES_DIR = Path(tmp)
            daemon = ds_mod.SpaceDaemon(dry_run=True)
            t = threading.Thread(target=daemon.serve_forever, daemon=True)
            t.start()
            try:
                # Wait for ctl.sock
                for _ in range(50):
                    if ds_mod.SOCK_PATH.exists():
                        break
                    threading.Event().wait(0.05)

                sess = desktop_mcp.DesktopSession({"DOS_AGENT": "codex", "CODEX_THREAD_ID": "recover-1"})
                sp1 = sess.ensure_space()
                # Release space externally
                daemon.release(sp1["instance_id"])
                # Next ensure_space must detect stale instance_id and allocate a fresh instance
                sp2 = sess.ensure_space()
                self.assertNotEqual(sp1["instance_id"], sp2["instance_id"])
                # Launch must go through daemon slice RPC
                launched = sess.launch(["dos-chromium", "about:blank"])
                self.assertEqual(launched["instance_id"], sp2["instance_id"])
                self.assertEqual(launched["slice"], sp2["slice"])
            finally:
                sess.close()
                daemon.stop_event.set()
                t.join(timeout=3)
                desktop_mcp.SPACES_DIR = old_spaces

    def test_system_telemetry_tool(self) -> None:
        resp = desktop_mcp.handle_rpc(
            self.sess,
            {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "system_telemetry", "arguments": {}}},
        )
        assert resp is not None
        self.assertFalse(resp["result"].get("isError", False))
        payload = json.loads(resp["result"]["content"][0]["text"])
        self.assertGreaterEqual(payload["cpus"], 1)
        self.assertIn("/", payload["disks"])


if __name__ == "__main__":
    unittest.main()
