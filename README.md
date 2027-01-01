# DOS (Dedicated Omarchy Agent OS)

[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](https://github.com/the-shop/mitnc/blob/v1.1/LICENSE)

> [!WARNING]
> **早期 Alpha 版本（`0.2.3`）——请谨慎使用。**
> 裸机安装模式会**清空整块内置磁盘且不启用磁盘加密**，同时授予本机 Agent **免密 `sudo`** 与完全控制权。在运行任何安装或系统级改动前，请务必完整阅读下方的[它会对你的电脑做什么](#它会对你的电脑做什么)与[当前状态与限制](#当前状态与限制)。

---

## DOS 不是给你用的

DOS 是给你的 AI 编码智能体（Claude Code / Codex / T3 Code）用的。

- 如果你只有一台电脑，**不要装 DOS**。
- 如果你打算亲自打开屏幕、把这台机器当日常主力桌面使用，**不要装 DOS**（DOS 会屏蔽蓝牙、打印、休眠等人类桌面服务）。
- 如果你需要一个由外部大厂长期托管、开箱零风险的企业级发行版，**不要装 DOS**。

DOS 不是一个从零发明的 Linux 发行版，而是基于 **Omarchy / Arch（Linux 7.3 + Btrfs + Limine + Snapper）** 打造的无妥协 Agent 运行时、root overlay、体检工具与裸机自动装机脚本集。如果你有闲置的笔记本或迷你主机，希望彻底甩掉权限拦截、分页卡死、多 Agent 抢屏幕、`/tmp` 写爆内存、合盖掉线和闲置独显发热，让机器 24/7 纯粹为智能体干活，DOS 就是为此而做的。

完整架构设计见 [ARCHITECTURE.md](ARCHITECTURE.md)，Agent 装机与排障规程见 [PLAYBOOK.md](PLAYBOOK.md)。

---

## 它会对你的电脑做什么

在执行前请清楚接受每一条后果：

- **裸机刷盘会清空整块内置磁盘**。`stick/install-baremetal.sh` 无法找回旧系统或旧文件（设有防误删保护：存在多块内置盘或未设 `DOS_ERASE_DISK=yes` 时拒绝擦除；安装完成后会在 `/boot/dos-installed-build-id` 写入标记，防止忘拔 U 盘造成循环重装）。
- **裸机模式无磁盘加密**。为了支持崩溃/断电后完全无人值守重启，裸机安装不使用 LUKS 加密——任何能物理接触该主机的人都能读取磁盘中的登录态。
- **Agent 拥有完整控制权**。启用 `/etc/sudoers.d/90-dos`（`%wheel` 全免密 `sudo`），Agent 可自行 `pacman` 安装依赖并修改系统设置。
- **永不休眠 + 崩溃自启**。屏蔽 `sleep`/`suspend`/`hibernate`/`hybrid-sleep` 与合盖休眠；开启 `kernel.panic=10`、`kernel.panic_on_oops=1` 与 30 秒硬件看门狗（内置 5 分钟重启循环熔断保护）。**若在已有 LUKS2 加密的机器上原地执行 `--dedicated`，崩溃自动重启后会停在 LUKS 密码界面——请先评估解锁方案。**
- **防火墙信任局域网与 Tailscale**。`/etc/dos/firewall.nft` 默认丢弃公网入站（仅放行仅密钥 SSH），但信任同局域网与 Tailscale 内网访问 Agent 启动的服务端口。
- **纯 Tailscale 远程组网，零遥测**。远程接入仅依赖 Tailscale；DOS 不会向任何第三方发送安装统计或遥测数据。

---

## 你需要什么

- 一台闲置的 **64 位 x86_64（Intel / AMD）** 电脑或笔记本：至少 **8 GiB 内存**、**32 GiB 以上磁盘**（推荐 **128 GiB+**，安装器会自动切出独立 32 GiB `ext4` 分区给 `/var/lib/t3`）。
- 裸机装机还需：一个 **8 GiB+ 的 U 盘**（制作镜像时会清空）、一台装有 `archiso` 的 Linux 主机用于构建 ISO、以及以太网线或普通 WPA 密码的 Wi-Fi。
- 一个 **Tailscale** 账号（用于远程加密内网接入）、GitHub SSH 公钥，以及 Claude / Codex / T3 Code 账号。

---

## 快速开始

### 让 Agent 帮你做（推荐）

在本机打开 Claude Code / Codex / T3 Code，直接把本仓库交给它：

```text
请先阅读 ~/Projects/DOS/README.md 和 PLAYBOOK.md，然后先只读运行 ./bin/dos-doctor --host <你的SSH主机> 检查现状，向我汇报后再决定是否执行改造或制作裸机安装 U 盘。
```

### 方式 1：裸机插 U 盘全自动装机（会清空目标盘）

```bash
# 1. 保存可选凭据到 ~/.config/dos/secrets/（0600 权限，永不入库）
./stick/secret.sh tailscale-authkey

# 2. 构建专属无人值守 ISO（预生成 SSH 主机密钥，输出到 stick/.cache/）
GITHUB_USER=<你的GitHub用户名> DOS_HOSTNAME=dos-dev DOS_ROLE=dev DOS_ERASE_DISK=yes \
  TS_AUTHKEY_FILE=~/.config/dos/secrets/tailscale-authkey \
  ./stick/build.sh

# 3. 写入 U 盘并逐字节校验 SHA-256（交互式二次确认）
./stick/flash.sh "$(cat stick/.cache/latest-dos-dev.path)"

# 4. 目标机器从 U 盘启动；安装完拔出 U 盘重启，控制端等待就绪并注册 MCP + GitHub
./stick/wait.sh dos-dev
./stick/desktop.sh dos-dev
./stick/github.sh dos-dev
```

更多构建参数、分区布局与故障排查见 [stick/README.md](stick/README.md)。

### 方式 2：将现有 Omarchy / Arch 节点原地转化为 DOS

```bash
# 1. 只读基线体检（--all 读取本地 gitignored 的 fleet.env）
cp fleet.example.env fleet.env
./bin/dos-doctor --all --smoke

# 2. 先演练，确认改动清单（远程 dry-run 零副作用）
./bin/dos-apply --host <ssh-alias> --role dev --dedicated --dry-run

# 3. 落地完整 DOS 运行时并注册 desktop MCP
./bin/dos-apply --host <ssh-alias> --role dev --dedicated
./stick/desktop.sh <ssh-alias>

# 散热受限且不需要独显的笔记本，可追加 --disable-nvidia 让独显进 PCIe D3cold 彻底断电降温
./bin/dos-apply --host <ssh-alias> --role dev --dedicated --disable-nvidia
```

---

## 核心能力与机内 CLI

- **每会话独立虚拟屏幕 + 6 GiB 内存围栏**：`dos-spaced` 管理最多 40 个 `:100..:139` `Xvnc + OpenBox` 空间，每个空间及通过 MCP `launch` 启动的浏览器均运行在独立 `dos-space-N.slice`（`MemoryMax=6G`、`MemorySwapMax=1G`），断连保活 30 分钟；`agent-shell.sh` 自动将私有 `DISPLAY` 注入对应 Claude Code / Codex 会话。
- **纯标准库 Computer-Use MCP（`desktop_mcp.py`）**：零外部依赖，提供 `screen_info`、`screenshot`、`click`、`move`、`drag`、`scroll`、`type_text`、`press_key`、`launch`、`windows`、`focus_window` 与 `system_telemetry`。
- **零废话 Agent Shell & Git**：全局关闭分页器/交互提示/npm 与 pip 升级横幅，启用 `core.fsmonitor=true`、`feature.manyFiles=true`、`fetch.parallel=8`、`rerere.enabled=true`。
- **24/7 自愈与笔记本保护**：`net-watchdog` 每 2 分钟自愈网络与 Tailscale（断网绝不重启）；`dos-janitor` 每 6 小时自动清理日志、缓存与高水位 `/boot`；`dos-kernel-check` 开机检测 pstore 崩溃与无驱动网卡；`90-dos-battery.conf` 限制 80% 充电防鼓包。

机内统一命令：

```bash
dos info                      # 查看版本、内核、角色与硬件
dos telemetry                 # 一行 JSON 输出 CPU/PSI/RAM/磁盘/温度，供 Agent 自调并发度
dos worktree feat/x           # 新建 git worktree 并原子 Btrfs CoW 复制 node_modules
dos space list                # 查看当前所有活跃 Agent 虚拟屏幕与 cgroup slice
dos guide catches             # 查看常见故障排障手册
dos doctor --smoke            # 运行本机全项健康体检 + MCP/屏幕冒烟测试
```

---

## 当前状态与限制

**当前版本：Alpha `0.2.3`**

### 已实际验证
- **自动化 CI（[`.github/workflows/ci.yml`](.github/workflows/ci.yml)）**：
  - `ubuntu-verify`：25 个 Shell 脚本逐一 `bash -n`、Python 零 `ResourceWarning` AST、`visudo -cf`、真实 `sudo nft -c -f` 防火墙规则校验、24 项 Python 单元/回归测试、全角色 `dos-apply` / `stick/build.sh` dry-run、密钥与私网地址防泄漏扫描、`dos-doctor --share` 脱敏验证。
  - `arch-live-verify`：在 `archlinux:latest` 容器内安装完整 GUI 栈，真实运行 `dos-space` + `Xvnc` + `OpenBox` + RFC 6143 RFB 握手 + `desktop_mcp.py` 截图/点击/进程回收端到端测试。
- **实体机验证**：已在两台 Omarchy 4.6.3 实体笔记本（Intel i5-1155G7 / MX450 与 AMD Ryzen 7 4800H / RTX 2060）上实测 `dos-doctor`、`t3code` cgroup 限额、Btrfs `@tmp` 子卷、禁休眠、RTX 2060 `D3cold` 硬件断电降温（待机 `54°C → 30°C`）以及真实 `Xvnc + desktop_mcp` 零警告测试。

### 尚未端到端真机验证
- **裸机 ISO 刷盘闭环尚未在实体硬盘或 KVM 中完整跑通一次**：`stick/build.sh` + `stick/install-baremetal.sh` 虽已通过静态/回归测试与多轮深度审查，但尚未在本地执行真实 `mkarchiso` 构建与 `./tests/vm-install.sh` 全盘安装验证。**在往真实闲置 PC 刷 U 盘前，请先在具备 KVM + OVMF 的 Linux 主机上跑通 `./tests/vm-install.sh`。**

### 明确限制
- **不支持 ARM 处理器**（仅 x86_64）。
- **裸机装机仅支持单块内置盘**：存在多块内置盘时安装器会主动中止，需先物理断开其他数据盘。
- **无内置备份**：DOS 不负责备份你的代码，请随时推送 Git 远端。
- **Wi-Fi 仅支持普通 WPA 密码**：不支持需要浏览器登录的公共认证网络（Captive Portal）。
- **原地回滚与移除**：Btrfs 节点受 Snapper 快照保护（上限 3 份）；如需移除 DOS 原地配置，可恢复 `/etc/fstab.bak-dos` 与 `.bak-disabled` 备份并删除 `/etc/dos/`、`/etc/sudoers.d/90-dos`、`/etc/sysctl.d/90-dos.conf` 与对应 systemd 单元。

---

## 常见坑点速查（Known Catches）

完整排障手册见 [docs/known-catches.md](docs/known-catches.md)（机内可直接运行 `dos guide catches`）。以下 4 条最容易踩中：

1. **Tailscale 180 天密钥过期导致远程失联**
   - **Check**：`tailscale status --json | jq -r .Self.KeyExpiry`（`null` 表示永不过期）
   - **Do**：在 [Tailscale Admin Console](https://login.tailscale.com/admin/machines) 中为每台 DOS 节点开启 **Disable key expiry**。
2. **已有 LUKS2 加密的机器开启 `--dedicated` 自动重启会卡死在密码界面**
   - **Check**：`lsblk -no FSTYPE | grep -i luks && sysctl -n kernel.panic`
   - **Do**：在去掉加密或配置好 TPM2 / 远程 KVM 解锁前，保持 `kernel.panic=0`，不要在加密主机上启用无人值守自动重启。
3. **NVIDIA Turing Mobile（如 RTX 2060 `TU106M`）热重启后失效且卡在 `D0` 白白发热**
   - **Check**：`sudo journalctl -b -k | grep -iE 'WPR2|RmInitAdapter'` 且 `cat /sys/bus/pci/devices/0000:00:01.1/power_state`
   - **Do**：若不用独显，运行 `./bin/dos-apply --role dev --disable-nvidia` 让 PCIe 根端口进入 `D3cold` 彻底断电降温；若仍需独显，需彻底关机断电 10 秒再冷启。
4. **`/boot` 分区被历史快照占满（>75%）**
   - **Check**：`df -h /boot && sudo snapper list`
   - **Do**：`sudo snapper cleanup number && sudo limine-snapper-sync`（`dos-janitor.timer` 也会在超过 80% 时自动触发）。

---

## 自动化测试

```bash
./tests/run-tests.sh          # 语法、密钥防泄漏、visudo/nftables、24 项单元测试与 dry-run 矩阵
./tests/vm-install.sh         # 需 KVM + OVMF + archiso：端到端构建 ISO 并在虚拟机完成全盘安装验收
```

---

## 致谢

DOS 的许多核心思路——包括“为智能体而不是人类设计系统”、按会话隔离的虚拟屏幕与 cgroup 内存围栏、无阻塞 `desktop` MCP、`agent-shell` 自动注入 `DISPLAY`、带防循环熔断的硬件看门狗、网络自愈、以及诚实透明的 `doctor` 与排障手册工作流——均深受 Theo 与社区项目 **[pingdotgg/t3os](https://github.com/pingdotgg/t3os)** 启发并借鉴了其设计理念。同时感谢 **[Omarchy](https://omarchy.org/)** 提供出色的 Arch Linux 底座，以及 **[the-shop/mitnc](https://github.com/the-shop/mitnc)** 提供 `MITNC-1.1` 协议文本。

## License

本项目采用 **[MITNC-1.1](LICENSE)**（MIT + No Capture License）。

- 这是一份**源码可用（Source-Available）**协议，**不是 OSI 开源协议**（GitHub 页面会显示为 `Other`）。
- 除协议第 2 条定义的受限主体（Excluded Parties）外，任何人均可免费使用、修改、分发与商用。
- 本仓库中由我方编写的脚本均包含 `SPDX-License-Identifier: LicenseRef-MITNC-1.1` 与 EU 2019/790 Art. 4(3) TDM 保留声明；本说明不构成法律建议。
