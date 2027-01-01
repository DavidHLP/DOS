#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""DOS Desktop & Telemetry MCP Server (pure Python stdlib, JSON-RPC 2.0 over stdio).

Gives Claude Code, Codex, and T3 Code direct per-session computer-use controls
backed by `dos-space` (isolated Xvnc + OpenBox + cgroup slice) plus fast host
telemetry so agents can self-throttle builds and tests.
"""

from __future__ import annotations

import base64
import json
import os
import shutil
import socket
import stat
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any

PROTOCOL_VERSION = "2024-11-05"
SERVER_INFO = {"name": "dos-desktop", "version": "0.2.0"}
SPACES_DIR = Path(os.environ.get("DOS_SPACES_DIR", "/tmp/dos-spaces"))
SHARED_DISPLAY = os.environ.get("DOS_DISPLAY", "")

BUTTONS = {"left": "1", "middle": "2", "right": "3"}
SCROLL_MAP = {"up": "4", "down": "5", "left": "6", "right": "7"}

TOOLS: list[dict[str, Any]] = [
    {
        "name": "screen_info",
        "description": "Allocate (or reuse) this session's private isolated X11 screen and return its DISPLAY, geometry, and VNC port. Call before launching GUI apps from shell.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "geometry": {"type": "string", "description": "Optional WxH geometry (default 1440x900)"}
            },
        },
    },
    {
        "name": "screenshot",
        "description": "Capture a PNG screenshot of the session's screen.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "click",
        "description": "Click mouse button at (x, y).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "x": {"type": "integer"},
                "y": {"type": "integer"},
                "button": {"type": "string", "enum": ["left", "middle", "right"], "default": "left"},
                "clicks": {"type": "integer", "minimum": 1, "maximum": 3, "default": 1},
            },
            "required": ["x", "y"],
        },
    },
    {
        "name": "move",
        "description": "Move mouse pointer to (x, y).",
        "inputSchema": {
            "type": "object",
            "properties": {"x": {"type": "integer"}, "y": {"type": "integer"}},
            "required": ["x", "y"],
        },
    },
    {
        "name": "drag",
        "description": "Drag from (x1, y1) to (x2, y2).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "x1": {"type": "integer"},
                "y1": {"type": "integer"},
                "x2": {"type": "integer"},
                "y2": {"type": "integer"},
                "button": {"type": "string", "enum": ["left", "middle", "right"], "default": "left"},
            },
            "required": ["x1", "y1", "x2", "y2"],
        },
    },
    {
        "name": "scroll",
        "description": "Scroll wheel at (x, y).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "x": {"type": "integer"},
                "y": {"type": "integer"},
                "direction": {"type": "string", "enum": ["up", "down", "left", "right"], "default": "down"},
                "amount": {"type": "integer", "minimum": 1, "maximum": 30, "default": 3},
            },
            "required": ["x", "y"],
        },
    },
    {
        "name": "type_text",
        "description": "Type literal text into the focused window.",
        "inputSchema": {
            "type": "object",
            "properties": {"text": {"type": "string"}},
            "required": ["text"],
        },
    },
    {
        "name": "press_key",
        "description": "Send an X11 key combination (e.g. Return, Escape, ctrl+l, alt+Tab).",
        "inputSchema": {
            "type": "object",
            "properties": {"key": {"type": "string"}},
            "required": ["key"],
        },
    },
    {
        "name": "launch",
        "description": "Launch a GUI application detached inside this session's isolated screen (e.g. command=['dos-chromium', 'https://example.com']).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "command": {"type": "array", "items": {"type": "string"}, "minItems": 1}
            },
            "required": ["command"],
        },
    },
    {
        "name": "windows",
        "description": "List visible windows in this session's screen.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "focus_window",
        "description": "Focus a window by X11 window ID.",
        "inputSchema": {
            "type": "object",
            "properties": {"window_id": {"type": "string"}},
            "required": ["window_id"],
        },
    },
    {
        "name": "system_telemetry",
        "description": "Return compact host telemetry (CPU cores, loadavg, PSI pressure, free RAM, disk space, temperatures) so the agent can choose safe concurrency.",
        "inputSchema": {"type": "object", "properties": {}},
    },
]


class DesktopSession:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.input_lock = threading.Lock()
        self.conn: socket.socket | None = None
        self.conn_io: Any = None
        self.space: dict[str, Any] = {}
        self.session_key = (
            os.environ.get("CLAUDE_CODE_SESSION_ID")
            or os.environ.get("CODEX_THREAD_ID")
            or f"pid-{os.getpid()}"
        )

    def ensure_space(self, geometry: str = "") -> dict[str, Any]:
        if SHARED_DISPLAY:
            return {"display": SHARED_DISPLAY, "shared": True}
        with self.lock:
            if self.space and self.conn is not None:
                return self.space
            if SPACES_DIR.exists():
                st = os.lstat(SPACES_DIR)
                if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid():
                    raise RuntimeError(f"{SPACES_DIR} is not owned by uid {os.getuid()}")
            sock_path = SPACES_DIR / "ctl.sock"
            conn = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            conn.settimeout(15.0)
            try:
                conn.connect(str(sock_path))
            except OSError as exc:
                conn.close()
                raise RuntimeError(
                    f"dos-spaced is not reachable at {sock_path} ({exc}). "
                    "Start it with `systemctl --user start dos-spaced.service`."
                ) from None
            io = conn.makefile("rwb", buffering=0)
            req = {"op": "acquire", "key": self.session_key, "geometry": geometry, "hold": True}
            io.write((json.dumps(req) + "\n").encode("utf-8"))
            line = io.readline().decode("utf-8", errors="replace").strip()
            resp = json.loads(line)
            if not resp.get("ok"):
                conn.close()
                raise RuntimeError(resp.get("error", "failed to acquire space"))
            self.conn = conn
            self.conn_io = io
            self.space = resp["space"]
            return self.space

    def _xenv(self) -> dict[str, str]:
        sp = self.ensure_space()
        env = os.environ.copy()
        env["DISPLAY"] = sp["display"]
        return env

    def _xdotool(self, *args: str) -> str:
        with self.input_lock:
            proc = subprocess.run(
                ["xdotool", *args],
                env=self._xenv(),
                capture_output=True,
                text=True,
                timeout=15,
            )
        if proc.returncode != 0:
            raise RuntimeError(proc.stderr.strip() or f"xdotool exited {proc.returncode}")
        return proc.stdout.strip()

    def screenshot(self) -> bytes:
        env = self._xenv()
        if shutil.which("import"):
            cmd = ["import", "-window", "root", "png:-"]
        elif shutil.which("magick"):
            cmd = ["magick", "import", "-window", "root", "png:-"]
        else:
            raise RuntimeError("Neither ImageMagick `import` nor `magick` is installed")
        proc = subprocess.run(cmd, env=env, capture_output=True, timeout=20)
        if proc.returncode != 0 or not proc.stdout:
            raise RuntimeError(proc.stderr.decode("utf-8", errors="replace").strip() or "screenshot failed")
        return proc.stdout

    def launch(self, command: list[str]) -> dict[str, Any]:
        sp = self.ensure_space()
        env = os.environ.copy()
        env["DISPLAY"] = sp["display"]
        proc = subprocess.Popen(
            command,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        return {"pid": proc.pid, "display": sp["display"], "command": command}

    def windows(self) -> list[dict[str, str]]:
        out = self._xdotool("search", "--onlyvisible", "--name", ".*")
        items: list[dict[str, str]] = []
        for wid in out.splitlines():
            wid = wid.strip()
            if not wid:
                continue
            try:
                name = self._xdotool("getwindowname", wid)
            except RuntimeError:
                name = ""
            items.append({"window_id": wid, "title": name})
        return items


def collect_telemetry() -> dict[str, Any]:
    meminfo: dict[str, int] = {}
    try:
        for line in Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            parts = line.split(":")
            if len(parts) == 2:
                vals = parts[1].strip().split()
                if vals and vals[0].isdigit():
                    meminfo[parts[0]] = int(vals[0])
    except OSError:
        pass

    psi: dict[str, str] = {}
    for res in ("cpu", "memory", "io"):
        p = Path(f"/proc/pressure/{res}")
        if p.exists():
            try:
                psi[res] = p.read_text(encoding="utf-8").splitlines()[0]
            except OSError:
                pass

    disks: dict[str, dict[str, float]] = {}
    for mp in ("/", "/home", "/tmp", "/boot"):
        if os.path.exists(mp):
            st = shutil.disk_usage(mp)
            disks[mp] = {
                "free_gb": round(st.free / (1024**3), 2),
                "used_pct": round((st.used / st.total) * 100, 1) if st.total else 0.0,
            }

    temps: dict[str, int] = {}
    hwmon_root = Path("/sys/class/hwmon")
    if hwmon_root.exists():
        for h in sorted(hwmon_root.glob("hwmon*")):
            tfile = h / "temp1_input"
            nfile = h / "name"
            if tfile.exists() and nfile.exists():
                try:
                    name = nfile.read_text(encoding="utf-8").strip()
                    val = int(tfile.read_text(encoding="utf-8").strip()) // 1000
                    if name in ("k10temp", "coretemp", "amdgpu", "acpitz", "nvme"):
                        temps[name] = val
                except (OSError, ValueError):
                    pass

    return {
        "cpus": os.cpu_count() or 1,
        "loadavg": [round(x, 2) for x in os.getloadavg()],
        "ram_total_mb": meminfo.get("MemTotal", 0) // 1024,
        "ram_avail_mb": meminfo.get("MemAvailable", 0) // 1024,
        "swap_free_mb": meminfo.get("SwapFree", 0) // 1024,
        "psi": psi,
        "disks": disks,
        "temps_c": temps,
    }


def call_tool(sess: DesktopSession, name: str, args: dict[str, Any]) -> dict[str, Any]:
    if name == "system_telemetry":
        return {"content": [{"type": "text", "text": json.dumps(collect_telemetry())}]}
    if name == "screen_info":
        sp = sess.ensure_space(str(args.get("geometry", "")))
        return {"content": [{"type": "text", "text": json.dumps(sp)}]}
    if name == "screenshot":
        png = sess.screenshot()
        return {
            "content": [
                {
                    "type": "image",
                    "data": base64.b64encode(png).decode("ascii"),
                    "mimeType": "image/png",
                }
            ]
        }
    if name == "click":
        btn = BUTTONS.get(str(args.get("button", "left")), "1")
        clicks = int(args.get("clicks", 1))
        sess._xdotool("mousemove", str(int(args["x"])), str(int(args["y"])), "click", "--repeat", str(clicks), btn)
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "move":
        sess._xdotool("mousemove", str(int(args["x"])), str(int(args["y"])))
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "drag":
        btn = BUTTONS.get(str(args.get("button", "left")), "1")
        sess._xdotool(
            "mousemove", str(int(args["x1"])), str(int(args["y1"])),
            "mousedown", btn,
            "mousemove", "--sync", str(int(args["x2"])), str(int(args["y2"])),
            "mouseup", btn,
        )
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "scroll":
        btn = SCROLL_MAP.get(str(args.get("direction", "down")), "5")
        amount = int(args.get("amount", 3))
        sess._xdotool("mousemove", str(int(args["x"])), str(int(args["y"])), "click", "--repeat", str(amount), btn)
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "type_text":
        sess._xdotool("type", "--clearmodifiers", "--delay", "12", "--", str(args["text"]))
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "press_key":
        sess._xdotool("key", "--clearmodifiers", str(args["key"]))
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "launch":
        cmd = [str(x) for x in args["command"]]
        info = sess.launch(cmd)
        return {"content": [{"type": "text", "text": json.dumps(info)}]}
    if name == "windows":
        return {"content": [{"type": "text", "text": json.dumps(sess.windows())}]}
    if name == "focus_window":
        sess._xdotool("windowactivate", "--sync", str(args["window_id"]))
        return {"content": [{"type": "text", "text": "ok"}]}
    raise ValueError(f"Unknown tool: {name}")


def handle_rpc(sess: DesktopSession, msg: dict[str, Any]) -> dict[str, Any] | None:
    method = msg.get("method", "")
    req_id = msg.get("id")

    if method == "notifications/initialized":
        return None
    if method == "ping":
        return {"jsonrpc": "2.0", "id": req_id, "result": {}}
    if method == "initialize":
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": PROTOCOL_VERSION,
                "capabilities": {"tools": {}},
                "serverInfo": SERVER_INFO,
            },
        }
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}}
    if method == "tools/call":
        params = msg.get("params") or {}
        tname = str(params.get("name", ""))
        targs = params.get("arguments") or {}
        try:
            result = call_tool(sess, tname, targs)
            return {"jsonrpc": "2.0", "id": req_id, "result": result}
        except Exception as exc:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "isError": True,
                    "content": [{"type": "text", "text": f"error: {exc}"}],
                },
            }
    if req_id is not None:
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": -32601, "message": f"Method not found: {method}"},
        }
    return None


def main() -> int:
    sess = DesktopSession()
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError as exc:
            out = {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": str(exc)}}
            sys.stdout.write(json.dumps(out) + "\n")
            sys.stdout.flush()
            continue
        resp = handle_rpc(sess, msg)
        if resp is not None:
            sys.stdout.write(json.dumps(resp) + "\n")
            sys.stdout.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
