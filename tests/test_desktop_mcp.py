# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Unit tests for DOS desktop_mcp.py JSON-RPC MCP server."""

from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "stick/root/usr/local/lib/dos"))
import desktop_mcp  # noqa: E402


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

    def test_tools_list_complete(self) -> None:
        resp = desktop_mcp.handle_rpc(self.sess, {"jsonrpc": "2.0", "id": 3, "method": "tools/list"})
        assert resp is not None
        names = {t["name"] for t in resp["result"]["tools"]}
        expected = {
            "screen_info",
            "screenshot",
            "click",
            "move",
            "drag",
            "scroll",
            "type_text",
            "press_key",
            "launch",
            "windows",
            "focus_window",
            "system_telemetry",
        }
        self.assertTrue(expected.issubset(names))

    def test_system_telemetry_tool(self) -> None:
        resp = desktop_mcp.handle_rpc(
            self.sess,
            {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "system_telemetry", "arguments": {}}},
        )
        assert resp is not None
        self.assertFalse(resp["result"].get("isError", False))
        payload = json.loads(resp["result"]["content"][0]["text"])
        self.assertGreaterEqual(payload["cpus"], 1)
        self.assertIn("ram_total_mb", payload)
        self.assertIn("disks", payload)
        self.assertIn("/", payload["disks"])

    def test_unknown_method_and_tool(self) -> None:
        m = desktop_mcp.handle_rpc(self.sess, {"jsonrpc": "2.0", "id": 5, "method": "nope"})
        assert m is not None
        self.assertEqual(m["error"]["code"], -32601)

        t = desktop_mcp.handle_rpc(
            self.sess,
            {"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "nonexistent", "arguments": {}}},
        )
        assert t is not None
        self.assertTrue(t["result"]["isError"])


if __name__ == "__main__":
    unittest.main()
