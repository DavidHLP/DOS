# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Unit tests for dos-space per-session display daemon (including Codex review regressions)."""

from __future__ import annotations

import importlib.machinery
import importlib.util
import socket
import struct
import tempfile
import threading
import time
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
        self.mod.BY_DISP_DIR = self.mod.SPACES_DIR / "by-display"
        self.mod.MAX_IDLE_SPACES = 2
        self.daemon = self.mod.SpaceDaemon(dry_run=True)
        self.daemon._ensure_dirs()

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_acquire_reuse_instance_id_and_profile_lifecycle(self) -> None:
        s1 = self.daemon.acquire(client_id=1, key="sess-abc", geom="1280x800")
        self.assertEqual(s1["slot"], 0)
        self.assertEqual(s1["display"], ":100")
        self.assertTrue(s1["instance_id"])
        self.assertTrue(Path(s1["profile_dir"]).is_dir())
        self.assertEqual((self.mod.BY_KEY_DIR / "sess-abc").read_text().strip(), ":100")
        self.assertEqual((self.mod.BY_DISP_DIR / "100.profile").read_text().strip(), s1["profile_dir"])

        # Re-acquiring with same key reuses slot 0 & same instance_id
        s1_again = self.daemon.acquire(client_id=2, key="sess-abc")
        self.assertEqual(s1_again["instance_id"], s1["instance_id"])
        self.assertEqual(s1_again["clients"], 2)

        # Releasing destroys instance profile dir so next session cannot inherit old Chrome data
        self.daemon.release(s1["instance_id"])
        self.assertFalse(Path(s1["profile_dir"]).exists())
        self.assertIsNone(self.daemon.check_instance(s1["instance_id"]))

        # New session on slot 0 gets a brand-new instance_id and profile_dir
        s1_new = self.daemon.acquire(client_id=3, key="sess-abc")
        self.assertNotEqual(s1_new["instance_id"], s1["instance_id"])
        self.assertNotEqual(s1_new["profile_dir"], s1["profile_dir"])

    def test_hold_false_does_not_clear_idle_since(self) -> None:
        """Regression: CLI acquire (hold=False) must NOT make a zero-client space immortal."""
        s1 = self.daemon.acquire(client_id=None, key="cli-only")
        self.assertIsNotNone(s1["idle_since"])
        sp = self.daemon.spaces[s1["slot"]]
        sp.idle_since = time.time() - 500

        # Calling acquire(hold=False) again must preserve idle_since
        s1_repeat = self.daemon.acquire(client_id=None, key="cli-only")
        self.assertIsNotNone(s1_repeat["idle_since"])
        self.assertEqual(s1_repeat["clients"], 0)

    def test_launch_in_space_binds_slice_and_profile(self) -> None:
        s1 = self.daemon.acquire(client_id=1, key="browser-test")
        res = self.daemon.launch_in_space(s1["instance_id"], ["dos-chromium", "about:blank"])
        self.assertEqual(res["slice"], "dos-space-0.slice")
        self.assertEqual(res["instance_id"], s1["instance_id"])
        self.assertEqual(res["profile_dir"], s1["profile_dir"])

    def test_rfb_complete_handshake(self) -> None:
        """Regression: verify RFC 6143 RFB 3.8 handshake completes cleanly."""
        s_client, s_server = socket.socketpair()
        try:
            def mock_rfb_server() -> None:
                s_server.sendall(b"RFB 003.008\n")
                assert s_server.recv(12) == b"RFB 003.008\n"
                s_server.sendall(b"\x01\x01")  # 1 security type: None (1)
                assert s_server.recv(1) == b"\x01"
                s_server.sendall(struct.pack("!I", 0))  # OK
                assert s_server.recv(1) == b"\x01"  # shared=1
                name = b"dos"
                s_server.sendall(struct.pack("!HH16sI", 1440, 900, b"\x00" * 16, len(name)) + name)

            t = threading.Thread(target=mock_rfb_server)
            t.start()
            w, h = self.mod.rfb_complete_handshake(s_client)
            t.join(timeout=3)
            self.assertEqual((w, h), (1440, 900))
        finally:
            s_client.close()
            s_server.close()

    def test_idle_eviction_and_release(self) -> None:
        for i in range(3):
            self.daemon.acquire(client_id=10 + i, key=f"k{i}")
            self.daemon.detach_client(10 + i)
        keys = {sp["key"] for sp in self.daemon.list_spaces()}
        self.assertEqual(keys, {"k1", "k2"})
        self.assertFalse((self.mod.BY_KEY_DIR / "k0").exists())

        removed = self.daemon.release("k1")
        self.assertEqual(removed, [1])
        self.assertEqual(len(self.daemon.list_spaces()), 1)

        removed_all = self.daemon.release("all")
        self.assertEqual(len(removed_all), 1)
        self.assertEqual(self.daemon.list_spaces(), [])

    def test_release_numeric_instance_id_does_not_collide_with_slot(self) -> None:
        """Regression: even if an instance_id were all-digits, release() matches instance_id before slot."""
        s1 = self.daemon.acquire(client_id=1, key="num-id")
        self.assertTrue(s1["instance_id"].startswith("sp-"))
        self.daemon.spaces[0].instance_id = "999999999"
        removed = self.daemon.release("999999999")
        self.assertEqual(removed, [0])
        self.assertEqual(self.daemon.list_spaces(), [])


if __name__ == "__main__":
    unittest.main()
