# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Real (non-dry-run) Xvnc + OpenBox + RFB + desktop_mcp integration test.

Runs automatically on any host/CI with Xvnc, openbox, xdotool, and ImageMagick installed;
cleanly skipped when those binaries are absent.
"""

from __future__ import annotations

import base64
import importlib.machinery
import importlib.util
import json
import shutil
import sys
import tempfile
import threading
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "stick/root/usr/local/lib/dos"))
import desktop_mcp  # noqa: E402


def _has_gui_stack() -> bool:
    return all(shutil.which(b) for b in ("Xvnc", "openbox", "xdotool")) and (
        shutil.which("import") is not None or shutil.which("magick") is not None
    )


def _load_dos_space():
    loader = importlib.machinery.SourceFileLoader(
        "dos_space_live", str(REPO_ROOT / "stick/root/usr/local/bin/dos-space")
    )
    spec = importlib.util.spec_from_loader("dos_space_live", loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


@unittest.skipUnless(_has_gui_stack(), "Requires Xvnc, openbox, xdotool, and ImageMagick")
class TestLiveXvncIntegration(unittest.TestCase):
    def test_live_space_mcp_screenshot_and_teardown(self) -> None:
        ds_mod = _load_dos_space()
        with tempfile.TemporaryDirectory() as tmp:
            old_spaces = desktop_mcp.SPACES_DIR
            ds_mod.SPACES_DIR = Path(tmp)
            ds_mod.SOCK_PATH = Path(tmp) / "ctl.sock"
            ds_mod.BY_KEY_DIR = Path(tmp) / "by-key"
            ds_mod.BY_DISP_DIR = Path(tmp) / "by-display"
            desktop_mcp.SPACES_DIR = Path(tmp)

            daemon = ds_mod.SpaceDaemon(dry_run=False)
            t = threading.Thread(target=daemon.serve_forever, daemon=True)
            t.start()
            sess = desktop_mcp.DesktopSession({"DOS_AGENT": "codex", "CODEX_THREAD_ID": "live-xvnc-test"})
            try:
                for _ in range(60):
                    if ds_mod.SOCK_PATH.exists():
                        break
                    threading.Event().wait(0.05)

                # 1. screen_info allocates a real Xvnc + OpenBox display
                info_resp = desktop_mcp.handle_rpc(
                    sess,
                    {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "screen_info", "arguments": {"geometry": "1024x768"}}},
                )
                assert info_resp is not None
                self.assertFalse(info_resp["result"].get("isError", False))
                sp = json.loads(info_resp["result"]["content"][0]["text"])
                self.assertRegex(sp["display"], r"^:1[0-9]{2}$")
                self.assertTrue(Path(sp["profile_dir"]).is_dir())

                # 2. screenshot captures a real PNG image from the live Xvnc display
                shot_resp = desktop_mcp.handle_rpc(
                    sess,
                    {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "screenshot", "arguments": {}}},
                )
                assert shot_resp is not None
                self.assertFalse(shot_resp["result"].get("isError", False))
                img_item = shot_resp["result"]["content"][0]
                self.assertEqual(img_item["type"], "image")
                self.assertEqual(img_item["mimeType"], "image/png")
                png_bytes = base64.b64decode(img_item["data"])
                self.assertTrue(png_bytes.startswith(b"\x89PNG\r\n\x1a\n"))

                # 3. click delivers real xdotool input to the live display
                click_resp = desktop_mcp.handle_rpc(
                    sess,
                    {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "click", "arguments": {"x": 100, "y": 100}}},
                )
                assert click_resp is not None
                self.assertFalse(click_resp["result"].get("isError", False))

                # 4. releasing destroys the space and its Chrome profile directory
                daemon.release(sp["instance_id"])
                self.assertFalse(Path(sp["profile_dir"]).exists())
            finally:
                sess.close()
                daemon.stop_event.set()
                t.join(timeout=5)
                desktop_mcp.SPACES_DIR = old_spaces


if __name__ == "__main__":
    unittest.main()
