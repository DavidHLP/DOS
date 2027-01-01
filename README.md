# DOS (Dedicated Omarchy Agent OS)

[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](https://github.com/the-shop/mitnc/blob/v1.1/LICENSE)

> **DOS 不是给人用的，是给 AI 智能体用的。**
> 以 Omarchy（Arch + Linux 7.3 + Btrfs + Limine + Snapper）为底座的专用 Agent 操作系统与无人值守裸机装机体系。

完整技术架构请见 [ARCHITECTURE.md](ARCHITECTURE.md)，Agent 装机与排障规程见 [PLAYBOOK.md](PLAYBOOK.md)。

## 为什么做彻底的 DOS

- **零人类桌面包袱**：屏蔽 `cups` / `bluetooth` / `ModemManager` / `colord` / `packagekit`，禁用系统休眠与合盖休眠，强制非交互式无分页 Shell 与高速并行 Git 默认配置（`GIT_PAGER=cat`、`GIT_TERMINAL_PROMPT=0`、`core.fsmonitor=true`、`feature.manyFiles=true`、关闭 npm/pip 废话横幅省 Token）。
- **彻底专用机（Dedicated-Only）**：裸机 U 盘安装默认无加密 Btrfs 多子卷（`@`、`@home`、`@tmp`、`@log`、`@pkg`、`@t3`），全免密 `sudo`，`kernel.panic=10` 崩溃自启，带 5 分钟熔断保护的硬件看门狗（`hw-watchdog-load.service`）。
- **每会话独立虚拟屏幕 + cgroup 内存围栏**：`dos-spaced` 管理最多 40 个独立 `Xvnc + OpenBox` 空间（`:100..:139`），每个空间跑在独立 `dos-space-N.slice`（`MemoryMax=6G`、`MemorySwapMax=1G`），配合纯 Python stdlib 的 `desktop_mcp.py` 与 `agent-shell.sh` 自动将 `DISPLAY` 注入对应 Claude Code / Codex 会话。
- **Btrfs CoW 极速 Worktree**：`dos worktree <branch>` 利用 Btrfs `cp --reflink=always` 亚秒级零空间复制 `node_modules` / `.venv`。
- **24/7 自愈**：`net-watchdog` 每 2 分钟自愈网络、Tailscale、FRP 与无头 VPN（断网绝不重启）；`dos-janitor` 每 6 小时自动回收日志与缓存；`dos-kernel-check` 开机检测 pstore 崩溃与无驱动网卡；`90-dos-battery.conf` 限制 80% 充电防笔记本鼓包；支持闲置 NVIDIA 独显硬件 `D3cold` 断电降温。
- **国内多路高可用网络**：内置 `profiles/net-cn/ssh-route`（Tailscale → STCP → FRP 公网兜底自动择路）与无头 VPN 模板。

## 两种落地方式

### 方式 1：裸机插 U 盘全自动装机

```bash
# 1. 保存可选凭据到 ~/.config/dos/secrets/（永不入库）
./stick/secret.sh tailscale-authkey

# 2. 构建专属无人值守 Arch/Omarchy 安装 ISO
GITHUB_USER=DavidHLP DOS_HOSTNAME=dos-dev DOS_ROLE=dev DOS_ERASE_DISK=yes \
  TS_AUTHKEY_FILE=~/.config/dos/secrets/tailscale-authkey \
  ./stick/build.sh

# 3. 写入 U 盘并逐字节校验 SHA-256
./stick/flash.sh stick/.cache/dos-0.2.0-*.iso

# 4. 目标机器从 U 盘启动，控制端等待就绪并注册 MCP + GitHub
./stick/wait.sh dos-dev
./stick/desktop.sh dos-dev
./stick/github.sh dos-dev
```

### 方式 2：将现有 Omarchy / Linux 节点原地转化为完整 DOS

```bash
# 体检整套机群（含 agent-display 在线冒烟测试）
./bin/dos-doctor --all --smoke

# 原地部署完整专用 DOS 运行时（含免密 sudo、watchdog、nftables、dos-spaced、desktop_mcp）
./bin/dos-apply --host <ssh-alias> --role dev --dedicated

# 笔记本额外关闭闲置/异常 NVIDIA 独显降温（进入 PCIe D3cold）
./bin/dos-apply --host <ssh-alias> --role dev --dedicated --disable-nvidia

# 仅批量同步用户级工具与限额（免 sudo）
./bin/dos-apply --all --skip-system
```

## 机内 Agent CLI（`dos`）

```bash
dos info                      # 查看版本、内核、角色与硬件
dos telemetry                 # 一行 JSON 输出 CPU/PSI/RAM/磁盘/温度，供 Agent 自调并发度
dos worktree feat/x           # 新建 git worktree 并 Btrfs CoW 秒级复制 node_modules/.venv
dos space list                # 查看当前所有活跃 Agent 虚拟屏幕
dos guide catches             # 查看常见故障排障手册
dos doctor                    # 运行本机全项健康体检
```

## 自动化测试

```bash
./tests/run-tests.sh          # 语法、密钥防泄漏、dos-space/desktop_mcp/agent-shell 单元测试与 dry-run 矩阵
./tests/vm-install.sh         # 可选：在本地 KVM/QEMU 虚拟机中端到端验证裸机 ISO 全自动安装
```

## 致谢

DOS 的许多核心思路——包括“为智能体而不是人类设计系统”、按会话隔离的虚拟屏幕与 cgroup 内存围栏、无阻塞 `desktop` MCP、`agent-shell` 自动注入 `DISPLAY`、带防循环熔断的硬件看门狗、网络自愈与 `doctor` 体检工作流——均深受 Theo 与社区项目 **[pingdotgg/t3os](https://github.com/pingdotgg/t3os)** 启发并借鉴了其设计理念。同时感谢 **[Omarchy](https://omarchy.org/)** 提供出色的 Arch Linux 底座，以及 **[the-shop/mitnc](https://github.com/the-shop/mitnc)** 提供 `MITNC-1.1` 协议文本。

## License

[MITNC-1.1](LICENSE)（MIT + No Capture License，源码可用协议）。
