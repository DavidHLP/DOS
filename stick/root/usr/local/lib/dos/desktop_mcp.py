#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""DOS Desktop & Telemetry MCP Server (pure Python stdlib, JSON-RPC 2.0 over stdio).

- Uses identical session-key precedence to `agent-shell.sh` (`DOS_AGENT`).
- Verifies space liveness by `instance_id` on every call; auto-recovers if daemon restarts or space was released.
- Launches GUI apps through `dos-space` `launch` RPC so browsers enter `dos-space-N.slice` (6G memory cap).
- Strictly validates all JSON-RPC envelopes and arguments without crashing the server loop.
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
from pathlib import Path
from typing import Any

PROTOCOL_VERSION = "2024-11-05"
SERVER_INFO = {"name": "dos-desktop", "version": "0.2.1"}
SPACES_DIR = Path(os.environ.get("DOS_SPACES_DIR", "/tmp/dos-spaces"))
SHARED_DISPLAY = os.environ.get("DOS_DISPLAY", "")

BUTTONS = {"left": "1", "middle": "2", "right": "3"}
SCROLL_MAP = {"up": "4", "down": "5", "left": "6", "right": "7"}

TOOLS: list[dict[str, Any]] = [
    {
        "name": "screen_info",
        "description": "Allocate (or reuse) this session's private isolated X11 screen and return its DISPLAY, instance_id, slice, geometry, and VNC port.",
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
        "description": "Launch a GUI application inside this session's cgroup-limited slice (`dos-space-N.slice`, 6G cap).",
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
        "description": "Return compact host telemetry (CPU cores, loadavg, PSI pressure, free RAM, disk space, temperatures).",
        "inputSchema": {"type": "object", "properties": {}},
    },
]


def resolve_session_key(env: dict[str, str] | None = None) -> str:
    """Match agent-shell.sh session precedence exactly so nested Claude/Codex agents never diverge."""
    e = env if env is not None else os.environ
    agent = e.get("DOS_AGENT", "")
    if agent == "claude":
        key = e.get("CLAUDE_CODE_SESSION_ID", "")
    elif agent == "codex":
        key = e.get("CODEX_THREAD_ID", "")
    else:
        key = e.get("CLAUDE_CODE_SESSION_ID") or e.get("CODEX_THREAD_ID") or ""
    return key or f"pid-{os.getpid()}"


class DesktopSession:
    def __init__(self, env: dict[str, str] | None = None) -> None:
        self.lock = threading.Lock()
        self.input_lock = threading.Lock()
        self.conn: socket.socket | None = None
        self.conn_io: Any = None
        self.space: dict[str, Any] = {}
        self.session_key = resolve_session_key(env)

    def _close_conn_locked(self) -> None:
        if self.conn_io is not None:
            try:
                self.conn_io.close()
            except OSError:
                pass
        if self.conn is not None:
            try:
                self.conn.close()
            except OSError:
                pass
        self.conn = None
        self.conn_io = None
        self.space = {}

    def close(self) -> None:
        with self.lock:
            self._close_conn_locked()

    def _rpc_locked(self, req: dict[str, Any]) -> dict[str, Any]:
        assert self.conn_io is not None
        self.conn_io.write((json.dumps(req) + "\n").encode("utf-8"))
        raw = self.conn_io.readline()
        if not raw:
            raise ConnectionResetError("dos-spaced closed connection")
        return json.loads(raw.decode("utf-8", errors="replace"))

    def _connect_locked(self) -> None:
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
        self.conn = conn
        self.conn_io = conn.makefile("rwb", buffering=0)

    def ensure_space(self, geometry: str = "") -> dict[str, Any]:
        if SHARED_DISPLAY:
            return {"display": SHARED_DISPLAY, "shared": True}
        with self.lock:
            # Verify existing cached space is still alive and matches instance_id
            if self.space and self.conn is not None and self.space.get("instance_id"):
                try:
                    chk = self._rpc_locked({"op": "check", "instance_id": self.space["instance_id"]})
                    if chk.get("ok") and chk.get("space"):
                        self.space = chk["space"]
                        return self.space
                except (OSError, json.JSONDecodeError, ValueError):
                    pass
                self._close_conn_locked()

            self._connect_locked()
            try:
                resp = self._rpc_locked(
                    {"op": "acquire", "key": self.session_key, "geometry": geometry, "hold": True}
                )
            except Exception:
                self._close_conn_locked()
                raise
            if not resp.get("ok") or not resp.get("space"):
                self._close_conn_locked()
                raise RuntimeError(resp.get("error", "failed to acquire space"))
            self.space = resp["space"]
            return self.space

    def _xenv(self) -> dict[str, str]:
        sp = self.ensure_space()
        env = os.environ.copy()
        env["DISPLAY"] = sp["display"]
        if sp.get("profile_dir"):
            env["DOS_CHROME_PROFILE_DIR"] = sp["profile_dir"]
        if sp.get("instance_id"):
            env["DOS_SPACE_ID"] = sp["instance_id"]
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
        if SHARED_DISPLAY:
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

        # Launch via dos-space daemon so child process runs inside dos-space-N.slice (6G memory cap)
        with self.lock:
            resp = self._rpc_locked(
                {"op": "launch", "instance_id": sp["instance_id"], "command": command}
            )
            if not resp.get("ok"):
                raise RuntimeError(resp.get("error", "launch failed"))
            return resp["launch"]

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


def _req_int(args: dict[str, Any], field: str, lo: int | None = None, hi: int | None = None) -> int:
    if field not in args:
        raise ValueError(f"missing required integer field: {field}")
    val = args[field]
    if isinstance(val, bool) or not isinstance(val, int):
        raise ValueError(f"field '{field}' must be an integer")
    if lo is not None and val < lo:
        raise ValueError(f"field '{field}' must be >= {lo}")
    if hi is not None and val > hi:
        raise ValueError(f"field '{field}' must be <= {hi}")
    return val


def _opt_int(args: dict[str, Any], field: str, default: int, lo: int, hi: int) -> int:
    if field not in args:
        return default
    return _req_int(args, field, lo=lo, hi=hi)


def call_tool(sess: DesktopSession, name: str, args: dict[str, Any]) -> dict[str, Any]:
    if not isinstance(args, dict):
        raise ValueError("tool arguments must be a JSON object")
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
        clicks = _opt_int(args, "clicks", 1, lo=1, hi=3)
        sess._xdotool("mousemove", str(_req_int(args, "x")), str(_req_int(args, "y")), "click", "--repeat", str(clicks), btn)
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "move":
        sess._xdotool("mousemove", str(_req_int(args, "x")), str(_req_int(args, "y")))
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "drag":
        btn = BUTTONS.get(str(args.get("button", "left")), "1")
        sess._xdotool(
            "mousemove", str(_req_int(args, "x1")), str(_req_int(args, "y1")),
            "mousedown", btn,
            "mousemove", "--sync", str(_req_int(args, "x2")), str(_req_int(args, "y2")),
            "mouseup", btn,
        )
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "scroll":
        btn = SCROLL_MAP.get(str(args.get("direction", "down")), "5")
        amount = _opt_int(args, "amount", 3, lo=1, hi=30)
        sess._xdotool("mousemove", str(_req_int(args, "x")), str(_req_int(args, "y")), "click", "--repeat", str(amount), btn)
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "type_text":
        if "text" not in args:
            raise ValueError("missing required field: text")
        sess._xdotool("type", "--clearmodifiers", "--delay", "12", "--", str(args["text"]))
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "press_key":
        if "key" not in args:
            raise ValueError("missing required field: key")
        sess._xdotool("key", "--clearmodifiers", str(args["key"]))
        return {"content": [{"type": "text", "text": "ok"}]}
    if name == "launch":
        raw_cmd = args.get("command")
        if not isinstance(raw_cmd, list) or not raw_cmd:
            raise ValueError("command must be a non-empty array of strings")
        cmd = [str(x) for x in raw_cmd]
        info = sess.launch(cmd)
        return {"content": [{"type": "text", "text": json.dumps(info)}]}
    if name == "windows":
        return {"content": [{"type": "text", "text": json.dumps(sess.windows())}]}
    if name == "focus_window":
        if "window_id" not in args:
            raise ValueError("missing required field: window_id")
        sess._xdotool("windowactivate", "--sync", str(args["window_id"]))
        return {"content": [{"type": "text", "text": "ok"}]}
    raise ValueError(f"Unknown tool: {name}")


def handle_rpc(sess: DesktopSession, msg: Any) -> dict[str, Any] | None:
    if not isinstance(msg, dict):
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid Request: expected JSON object"}}

    if msg.get("jsonrpc") != "2.0":
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid Request: jsonrpc must be '2.0'"}}

    req_id = msg.get("id")
    if "id" in msg and (isinstance(req_id, bool) or not isinstance(req_id, (int, str, type(None)))):
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid Request: id must be string, integer, or null"}}

    method = msg.get("method")
    if not isinstance(method, str):
        return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32600, "message": "Invalid Request: method must be string"}}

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
        params = msg.get("params")
        if not isinstance(params, dict):
            return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32602, "message": "Invalid params: expected object"}}
        tname = params.get("name")
        targs = params.get("arguments", {})
        if not isinstance(tname, str) or not isinstance(targs, dict):
            return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32602, "message": "Invalid params: name must be string, arguments must be object"}}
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
    try:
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
            try:
                resp = handle_rpc(sess, msg)
            except Exception as exc:
                resp = {"jsonrpc": "2.0", "id": None, "error": {"code": -32603, "message": str(exc)}}
            if resp is not None:
                sys.stdout.write(json.dumps(resp) + "\n")
                sys.stdout.flush()
    finally:
        sess.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
