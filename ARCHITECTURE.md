# DOS Architecture (Dedicated Omarchy Agent OS)

DOS 是一套**以 Omarchy（Arch + Linux 7.3 + Btrfs + Limine + Snapper）为底座**、面向 AI 编码智能体（Claude Code / Codex / T3 Code / OpenCode）打造的**零妥协专用操作系统层与无人值守裸机装机体系**。

## 设计信条

1. **Omarchy 底座，零妥协专用化**：保留 Omarchy 领先的 7.3 内核、无 Snap、无 AppArmor 沙箱拦截、Btrfs 透明压缩/CoW 与 Limine + Snapper 回滚能力，在此之上借鉴 [pingdotgg/t3os](https://github.com/pingdotgg/t3os) 的 Agent-first 架构理念，构建完整的专用 Agent OS 运行时与裸机 U 盘构建器。
2. **专用机零阻断（Dedicated-Only）**：
   - 裸机装机采用**无加密 Btrfs 分区布局**（`@`、`@home`、`@tmp`、`@log`、`@pkg`、`@t3`），消除重启卡死在 LUKS 密码界面的单点故障。
   - **全免密 `sudo`**（`/etc/sudoers.d/90-dos`），Agent 可自主安装依赖并立即惠及同机所有线程。
   - **内核崩溃 10 秒自重启 + 防重启循环的硬件看门狗**（`kernel.panic=10`、`RuntimeWatchdogSec=30s`、`hw-watchdog-load.service` 5 分钟熔断保护）。
3. **每会话独立屏幕与 cgroup 内存围栏**：
   - `dos-spaced` 管理最多 40 个独立 `Xvnc + OpenBox` 空间（`:100..:139`），每个空间运行在独立的 `dos-space-N.slice`（默认 `MemoryMax=6G`、`MemorySwapMax=1G`），单个失控浏览器只会在自己的空间内被回收，绝不拖垮整机。
   - 空间按会话 Key（`CLAUDE_CODE_SESSION_ID` / `CODEX_THREAD_ID`）自动绑定，`agent-shell.sh` 通过 Claude Code `managed-settings.json` 与 Codex `BASH_ENV` 将 `DISPLAY` 透明注入对应会话的 Shell 命令；断开连接后保活 30 分钟支持恢复。
   - 内置纯 Python 标准库实现的 **`desktop_mcp.py`** MCP Server，零额外依赖提供截图、键鼠、窗口管理与隔离 Chrome/Chromium 启动能力。
4. **笔记本散热与国内多路网络原生增强**：
   - **散热与电池保护**：默认不盲目锁死 `performance` 导致旧笔记本过热降频；自动配置 80% 充电上限（`90-dos-battery.conf`）防鼓包；支持 NVIDIA 闲置/异常独显全链路 `D3cold` 硬件断电。
   - **三层冗余远程通道**：原生整合 Tailscale + 双 FRP（主隧道 + STCP）+ 无头 VPN + `ssh-route` 自动择路；`net-watchdog` 每 2 分钟自愈网络、Tailscale、FRP 与无头 VPN（断网绝不重启机器）。

## 八大子系统

| 子系统 | 核心路径 | 职责 |
|---|---|---|
| **1. 裸机刷机 U 盘** | `stick/build.sh`, `stick/install-baremetal.sh`, `stick/flash.sh`, `stick/find.sh`, `stick/wait.sh` | 生成含用户凭据与 `stick/root/` overlay 的定制无人值守 Arch/Omarchy 安装 ISO，自动分区（Btrfs 多子卷 + Limine）并首次启动完成纳管 |
| **2. 存储与历史审计** | `stick/install-baremetal.sh`, `/var/lib/dos/history.jsonl`, `10-dos-tmp.conf` | `@` / `@home` / `@tmp` / `@t3` 子卷隔离（`/tmp` 永不吃内存，`@t3` 独立避免 `/home` 写满拖垮 T3 数据库），全量变更写入只追加审计日志 |
| **3. 会话空间守护进程** | `usr/local/bin/dos-space`, `dos-spaced.service`, `dos-space-.slice.d/90-limit.conf` | Unix Socket (`/tmp/dos-spaces/ctl.sock`) 按需分配 `:100..:139` 独立 Xvnc+OpenBox 空间、每空间独立 cgroup 内存封顶、30 分钟断连回收 |
| **4. Computer-Use MCP** | `usr/local/lib/dos/desktop_mcp.py`, `usr/local/bin/dos-chromium` | 纯 Python stdlib JSON-RPC MCP 服务（`screen_info`、`screenshot`、`click`、`drag`、`scroll`、`type_text`、`press_key`、`launch`、`windows`、`focus_window`） |
| **5. Agent 注入与钩子** | `etc/dos/AGENTS.md`, `etc/claude-code/managed-settings.json`, `etc/codex/hooks.json`, `agent-shell.sh` | 自动注入整机能力说明、`DISPLAY` 隔离绑定、更新提示与每日 Agent CLI 自动更新 |
| **6. 网络、防火墙与自愈** | `etc/dos/firewall.nft`, `dos-firewall.service`, `usr/local/sbin/net-watchdog`, `profiles/net-cn/` | nftables 仅信任局域网与 Tailscale（兼容 Docker）、2 分钟网络/隧道自愈、控制端 `ssh-route` 多路择路 |
| **7. 内核、稳定性与热管理** | `90-dos.conf` (sysctl/limits/systemd/logind/sleep), `hw-watchdog-load.service`, `dos-kernel-check`, `90-dos-battery.conf`, `nvidia-d3cold/` | 崩溃 10s 自启、防循环看门狗、启动 pstore 崩溃检测、禁休眠、80% 电池保护与独显 `D3cold` 断电 |
| **8. 统一 CLI 与测试体系** | `usr/local/bin/dos`, `bin/dos-doctor`, `bin/dos-apply`, `tests/test_*.py`, `tests/vm-install.sh`, `.github/workflows/ci.yml` | 机内 `dos` CLI、跨机群体检/同步、Python 单元测试、密钥防泄漏扫描与 QEMU/KVM 全流程安装验收 |
