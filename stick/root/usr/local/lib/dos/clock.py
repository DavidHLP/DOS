#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Correct a wildly skewed hardware clock over HTTPS before TLS downloads fail."""

from __future__ import annotations

import email.utils
import http.client
import ssl
import subprocess
import sys
import time

HOST = "pkgs.tailscale.com"
DRIFT_THRESHOLD_SEC = 120


def _build_fallback_ssl_context() -> ssl.SSLContext:
    """Create a fallback context when local clock is too skewed for cert date checks."""
    ctx = ssl.create_default_context()
    # Must disable check_hostname BEFORE setting CERT_NONE (Python raises ValueError otherwise)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return ctx


def fetch_remote_epoch(host: str = HOST) -> int:
    ctx = ssl.create_default_context()
    try:
        conn = http.client.HTTPSConnection(host, 443, timeout=10, context=ctx)
        conn.request("HEAD", "/")
        resp = conn.getresponse()
        date_hdr = resp.getheader("Date")
        conn.close()
    except ssl.SSLCertVerificationError:
        conn = http.client.HTTPSConnection(host, 443, timeout=10, context=_build_fallback_ssl_context())
        conn.request("HEAD", "/")
        resp = conn.getresponse()
        date_hdr = resp.getheader("Date")
        conn.close()
    if not date_hdr:
        raise RuntimeError("No HTTP Date header returned")
    dt = email.utils.parsedate_to_datetime(date_hdr)
    return int(dt.timestamp())


def main() -> int:
    try:
        remote = fetch_remote_epoch()
    except Exception as exc:
        print(f"dos-clock: unable to fetch remote time ({exc})", file=sys.stderr)
        return 1
    local = int(time.time())
    drift = abs(remote - local)
    if drift > DRIFT_THRESHOLD_SEC:
        subprocess.run(["date", "-u", "-s", f"@{remote}"], check=True)
        print(f"dos-clock: corrected clock drift of {drift}s -> @{remote}")
    else:
        print(f"dos-clock: clock OK (drift {drift}s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
