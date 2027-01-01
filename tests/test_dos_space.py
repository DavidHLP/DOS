# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Unit tests for dos-space per-session display daemon."""

from __future__ import annotations

import importlib.machinery
import importlib.util
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DOS_SPACE_PATH = REPO_ROOT / "stick/root/usr/local/bin/dos-space"


def load_dos_space():
    loader = importlib.machinery.SourceFileLoader("dos_space_mod", str(DOS_SPACE_PATH))
    spec = importlib.util.spec_from_loader("dos_space_mod", loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestDosSpace(unittest.TestCase):
    def setUp(self) -> None:
        self.mod = load_dos_space()
        self.tmp = tempfile.TemporaryDirectory()
        self.mod.SPACES_DIR = Path(self.tmp.name)
        self.mod.SOCK_PATH = self.mod.SPACES_DIR / "ctl.sock"
        self.mod.BY_KEY_DIR = self.mod.SPACES_DIR / "by-key"
        self.mod.MAX_IDLE_SPACES = 2
        self.daemon = self.mod.SpaceDaemon(dry_run=True)
        self.daemon._ensure_dirs()

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_acquire_reuse_and_by_key_file(self) -> None:
        s1 = self.daemon.acquire(client_id=1, key="sess-abc", geom="1280x800")
        self.assertEqual(s1["slot"], 0)
        self.assertEqual(s1["display"], ":100")
        self.assertEqual(s1["geometry"], "1280x800")
        self.assertEqual((self.mod.BY_KEY_DIR / "sess-abc").read_text().strip(), ":100")

        # Re-acquiring with same key reuses slot 0
        s1_again = self.daemon.acquire(client_id=2, key="sess-abc")
        self.assertEqual(s1_again["slot"], 0)
        self.assertEqual(s1_again["clients"], 2)

        # Different key gets slot 1
        s2 = self.daemon.acquire(client_id=3, key="sess-def")
        self.assertEqual(s2["slot"], 1)
        self.assertEqual(s2["display"], ":101")

    def test_sanitize_key_and_geometry(self) -> None:
        self.assertEqual(self.mod._sanitize_key("../escape"), "")
        self.assertEqual(self.mod._sanitize_key("bad key"), "")
        self.assertEqual(self.mod._sanitize_key("valid_key-1.2"), "valid_key-1.2")
        self.assertEqual(self.mod._sanitize_geom("99999x1"), self.mod.DEFAULT_GEOM)
        self.assertEqual(self.mod._sanitize_geom("1920x1080"), "1920x1080")

    def test_idle_eviction_and_release(self) -> None:
        for i in range(3):
            self.daemon.acquire(client_id=10 + i, key=f"k{i}")
            self.daemon.detach_client(10 + i)
        # MAX_IDLE_SPACES=2 -> oldest (k0) must be evicted
        keys = {sp["key"] for sp in self.daemon.list_spaces()}
        self.assertEqual(keys, {"k1", "k2"})
        self.assertFalse((self.mod.BY_KEY_DIR / "k0").exists())

        removed = self.daemon.release("k1")
        self.assertEqual(removed, [1])
        self.assertEqual(len(self.daemon.list_spaces()), 1)

        removed_all = self.daemon.release("all")
        self.assertEqual(len(removed_all), 1)
        self.assertEqual(self.daemon.list_spaces(), [])

    def test_rpc_handler_ping_and_unknown_op(self) -> None:
        self.assertEqual(self.daemon.handle_request({"op": "ping"}, 1), {"ok": True, "pong": True})
        err = self.daemon.handle_request({"op": "bogus"}, 1)
        self.assertFalse(err["ok"])


if __name__ == "__main__":
    unittest.main()
