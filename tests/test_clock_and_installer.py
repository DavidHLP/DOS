# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Regression tests for clock.py fallback SSL context, archiso permissions, and installer safety."""

from __future__ import annotations

import ssl
import sys
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "stick/root/usr/local/lib/dos"))
import clock  # noqa: E402


class TestClockAndInstaller(unittest.TestCase):
    def test_clock_fallback_ssl_context_does_not_raise_value_error(self) -> None:
        """Regression: check_hostname=False must precede verify_mode=CERT_NONE."""
        ctx = clock._build_fallback_ssl_context()
        self.assertFalse(ctx.check_hostname)
        self.assertEqual(ctx.verify_mode, ssl.CERT_NONE)

    def test_build_sh_declares_archiso_file_permissions(self) -> None:
        """Regression (P0): archiso resets airootfs permissions unless declared in profiledef.sh."""
        text = (REPO_ROOT / "stick/build.sh").read_text(encoding="utf-8")
        self.assertIn('file_permissions["/opt/dos/install-baremetal.sh"]="0:0:755"', text)
        self.assertIn('file_permissions["/opt/dos/root/etc/sudoers.d/90-dos"]="0:0:440"', text)
        self.assertIn("DOS_ISO_OUT_DIR", text)

    def test_install_baremetal_uses_json_lsblk_and_anti_loop_marker(self) -> None:
        """Regression (P0): must use lsblk --json, strict blkid rc, and anti-boot-loop marker."""
        text = (REPO_ROOT / "stick/install-baremetal.sh").read_text(encoding="utf-8")
        self.assertIn("lsblk\", \"--json\"", text)
        self.assertIn("dos-installed-build-id", text)
        self.assertIn("BLKID_RC", text)
        self.assertIn("preflight_network_and_clock", text)
        self.assertIn("avahi", text)
        self.assertIn("dos-wifi.nmconnection", text)

    def test_dos_apply_runs_system_before_user(self) -> None:
        """Regression (P1): apply_system must run before apply_user so user units enable on first run."""
        text = (REPO_ROOT / "bin/dos-apply").read_text(encoding="utf-8")
        idx_sys = text.rfind('[ "$SKIP_SYSTEM" -eq 0 ] && apply_system')
        idx_usr = text.rfind('[ "$SKIP_USER" -eq 0 ] && apply_user')
        self.assertGreater(idx_sys, 0)
        self.assertGreater(idx_usr, idx_sys)


if __name__ == "__main__":
    unittest.main()
