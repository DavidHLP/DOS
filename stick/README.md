# DOS Bare-Metal Installer (`stick/`)

本目录用于构建面向 **Omarchy / Arch 底座** 的**定制无人值守刷机 U 盘**（每个 U 盘都内嵌你专属的 SSH 密钥、主机密钥、角色与网络配置，插上闲置 PC/笔记本即可全自动装成专用 DOS 节点）。

## 工作流

1. `stick/secret.sh`：交互式保存敏感凭据（Wi-Fi 密码、Tailscale Auth Key、FRP Token）到 `~/.config/dos/secrets/`（`0600`，永不入库）。
2. `stick/build.sh`：预生成新机器的 ED25519 SSH Host Key，使用 `archiso` 将 `stick/install-baremetal.sh`、`stick/root/` 全量 overlay 及你的配置打包成 `stick/.cache/dos-<version>-<commit>.iso`。
3. `stick/flash.sh`：列出可移动 U 盘，二次确认后写入并做全盘 SHA-256 逐字节校验。
4. 目标机器从 U 盘启动后，自动执行 `install-baremetal.sh`：
   - **安全防误删**：默认拒绝覆盖有分区的盘；仅在设置 `DOS_ERASE_DISK=yes` 且机内仅有 1 块内置盘时清空安装。
   - **无加密高性能 Btrfs 布局**：`2 GiB` FAT32 `/boot`（Limine）+ 整盘 Btrfs 子卷 `@`（`/`）、`@home`、`/tmp`（`@tmp`）、`@log`、`@pkg`、`@t3`（`/var/lib/t3`），全部 `noatime,compress=zstd:1,ssd,space_cache=v2`。
   - 写入完整 `stick/root/` overlay、免密 `sudo`、SSH 公钥与主机密钥，首次重启后由 `dos-firstboot.service` 自动收尾。
5. 控制端运行 `stick/wait.sh` 等待 `ready: <address>`，再运行 `stick/desktop.sh` 与 `stick/github.sh` 完成 MCP 注册与 GitHub 接入。

## 主要配置项（`DOS_CONFIG` 或环境变量）

| 变量 | 说明 | 默认值 |
|---|---|---|
| `DOS_USER` | 登录用户名 | 当前用户名 |
| `DOS_HOSTNAME` | 目标主机名 | `dos` |
| `DOS_ROLE` | `dev` \| `service` | `dev` |
| `DOS_TIMEZONE` | 时区 | `Asia/Shanghai` |
| `SSH_KEYS_FILE` / `GITHUB_USER` | 允许登录的 SSH 公钥来源（二选一） | 必填 |
| `DOS_ERASE_DISK` | 设为 `yes` 才允许清空单块内置盘 | `no` |
| `DOS_DISABLE_NVIDIA` | `1` 时内置 `nvidia-d3cold` 独显断电 4 件套 | `0` |
| `DOS_POWER_PROFILE` | 保留的默认电源策略（如 `power-saver` / `balanced`） | `power-saver` |
| `WIFI_SSID` / `WIFI_PASS_FILE` | 可选 Wi-Fi 凭据 | 仅以太网 |
| `TS_AUTHKEY_FILE` | 可选 Tailscale Auth Key 文件路径 | 手动加入 |
| `DOS_HOME` | 本地密钥与主机指纹目录 | `~/.config/dos` |
