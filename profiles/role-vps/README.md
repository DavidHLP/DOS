# `profiles/role-vps/` — 云端无头 VPS 节点

适用于 Ubuntu / Debian / Arch 云主机：
- 自动跳过笔记本合盖、`@tmp` Btrfs 子卷与 Snapper 逻辑。
- 对 `t3code.service` 默认施加适合 8 GiB 内存云主机的 cgroup 上限（`MemoryHigh=5G / MemoryMax=6G`）。
- 自动通过 `apt-get` 或 `pacman` 安装基础 CLI 工具链（`rg`、`fd`、`jq`、`sqlite3`、`ffmpeg`、`imagemagick`、`tigervnc`、`openbox`、`xdotool`）。
- 建议搭配仅密钥 SSH 登录 + 防火墙（仅放行 SSH/Tailscale）。
