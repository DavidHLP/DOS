# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Structural validation for DOS rootfs overlay, JSON configs, firewall, and license headers."""

from __future__ import annotations

import json
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
ROOT_OVERLAY = REPO_ROOT / "stick/root"


class TestDOSOverlay(unittest.TestCase):
    def test_version_and_license(self) -> None:
        ver_lines = (REPO_ROOT / "VERSION").read_text(encoding="utf-8").strip().splitlines()
        self.assertEqual(len(ver_lines), 2)
        self.assertRegex(ver_lines[0], r"^\d+\.\d+\.\d+$")

        lic = (REPO_ROOT / "LICENSE").read_text(encoding="utf-8")
        self.assertIn("MITNC-1.1", lic)
        self.assertIn("Copyright (c) 2027 DavidHLP", lic)

    def test_json_configs_valid(self) -> None:
        for rel in (
            "etc/claude-code/managed-settings.json",
            "etc/codex/hooks.json",
        ):
            data = json.loads((ROOT_OVERLAY / rel).read_text(encoding="utf-8"))
            self.assertIn("hooks", data)
            self.assertIn("SessionStart", data["hooks"])

    def test_dedicated_kernel_and_firewall(self) -> None:
        sysctl = (ROOT_OVERLAY / "etc/sysctl.d/90-dos.conf").read_text(encoding="utf-8")
        self.assertIn("kernel.panic = 10", sysctl)
        self.assertIn("kernel.panic_on_oops = 1", sysctl)

        nft = (ROOT_OVERLAY / "etc/dos/firewall.nft").read_text(encoding="utf-8")
        self.assertIn("table inet dos_firewall", nft)
        self.assertIn('iifname "tailscale0" accept', nft)
        self.assertIn("policy drop", nft)

        sudoers = (ROOT_OVERLAY / "etc/sudoers.d/90-dos").read_text(encoding="utf-8")
        self.assertIn("NOPASSWD: ALL", sudoers)

    def test_mitnc_headers_on_scripts(self) -> None:
        script_paths = [
            *sorted((REPO_ROOT / "bin").glob("*")),
            *sorted((REPO_ROOT / "stick").glob("*.sh")),
            *sorted((ROOT_OVERLAY / "usr/local/bin").glob("*")),
            *sorted((ROOT_OVERLAY / "usr/local/sbin").glob("*")),
            *sorted((ROOT_OVERLAY / "usr/local/lib/dos").glob("*")),
            REPO_ROOT / "profiles/net-cn/ssh-route",
        ]
        for p in script_paths:
            if not p.is_file():
                continue
            head = "\n".join(p.read_text(encoding="utf-8").splitlines()[:5])
            self.assertIn(
                "SPDX-License-Identifier: LicenseRef-MITNC-1.1",
                head,
                f"Missing MITNC-1.1 header in {p.relative_to(REPO_ROOT)}",
            )


if __name__ == "__main__":
    unittest.main()
