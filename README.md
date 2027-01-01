# DOS (David's Agent OS)

[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](https://github.com/the-shop/mitnc/blob/v1.1/LICENSE)

> 面向 AI 编码智能体（Claude Code / Codex / T3 Code）的个人 Linux 节点配置层、体检工具与运维手册。

DOS 不是从零造轮子的 Linux 发行版，而是参考 [pingdotgg/t3os](https://github.com/pingdotgg/t3os) 的思路，针对**多台真实笔记本 / 迷你主机 / VPS 混合机群**沉淀出的一套可复现配置层：

- **底座友好**：优先适配 Omarchy（Arch + Btrfs + Snapper + Limine），同时兼容常规 Ubuntu/Debian 节点，不强求清空整盘刷 U 盘。
- **回滚与安全优先**：保留 Btrfs Snapper 快照回滚与 LUKS2 磁盘安全边界（不盲开无人值守 `kernel.panic` 自动重启，避免卡死在 LUKS 解锁界面）。
- **面向笔记本散热**：默认尊重主机电源策略（如 `power-saver`），支持对闲置/异常 NVIDIA 独显做全链路 `D3cold` 硬件断电降温。
- **按角色分层**：区分常驻核心服务机（`service`）、重度并行开发机（`dev`）与云端主机（`vps`），用 cgroup 内存上限隔离 `t3code.service`，防止并行 Agent 拖垮核心服务。
- **按需并发 GUI**：内置 `agent-display`（按需启停 `Xvnc + OpenBox`，仅监听 `localhost`，空闲零开销）+ `playwright-cli` 多会话无头浏览器。

## 目录结构

```text
DOS/
├── README.md
├── PLAYBOOK.md                              # 给 Agent 读的装机、对齐与排障流程
├── fleet.example.env                        # 节点清单示例（本地使用 fleet.env，已 gitignore）
├── bin/
│   ├── dos-doctor                           # 单机/多机一键体检（支持 --all / --smoke / --share）
│   ├── dos-apply                            # 幂等配置落地脚本（支持 --all / --role / --dry-run）
│   └── agent-display                        # 独立虚拟显示管理器（Xvnc + OpenBox）
├── profiles/
│   ├── base/
│   │   ├── logind-no-sleep.conf             # 禁止合盖与空闲休眠
│   │   ├── tmpfiles-tmp-clean.conf          # /tmp 开机清空 + 7 天自动清理
│   │   └── mise.toml                        # 基础用户工具链基线（node/pnpm/uv/gh）
│   ├── net-cn/
│   │   ├── README.md                        # Tailscale + 双 FRP + 无头代理三层冗余方案
│   │   ├── ssh-route                        # 自动择路 SSH ProxyUseFdpass 脚本
│   │   ├── ssh-config.example               # 控制端 ~/.ssh/config 多路模板
│   │   ├── frpc-primary.service.template    # 主 FRP 隧道 user unit 模板
│   │   ├── frpc-stcp.service.template       # 备 STCP 隧道 user unit 模板
│   │   ├── frpc-stcp.toml.example           # STCP 占位配置模板
│   │   └── headless-vpn.service.template    # 无头 VPN 客户端 user unit 模板
│   ├── role-service/
│   │   ├── README.md                        # 常驻服务节点架构说明
│   │   ├── t3code-limits.conf               # 服务机 cgroup 内存限额（保护常驻服务）
│   │   └── docker-compose.example.yml       # Hindsight + Meilisearch 脱敏编排模板
│   ├── role-dev/
│   │   ├── t3code-limits.conf               # 开发机 cgroup 内存限额
│   │   └── nvidia-d3cold/                   # NVIDIA 独显持久化禁用 + D3cold 断电
│   └── role-vps/
│       ├── README.md                        # 云端 VPS 节点基线说明
│       └── t3code-limits.conf               # 8 GiB 云主机 cgroup 内存限额
├── docs/
│   └── known-catches.md                     # 机群真实踩坑与 Check/Do 排障手册
└── tests/
    ├── run-tests.sh                         # 语法、dry-run、脱敏与 CLI 自动化测试
    └── check-no-secrets.sh                  # 密钥与私网地址防泄漏守卫
```

## 快速开始

### 1. 体检本机或整个机群

```bash
# 体检本机
./bin/dos-doctor

# 体检单台 SSH 节点（可附加 --smoke 做虚拟屏幕冒烟测试）
./bin/dos-doctor --host service --role service
./bin/dos-doctor --host remote-dev --role dev --smoke

# 体检 fleet.env 中登记的全部节点
cp fleet.example.env fleet.env
./bin/dos-doctor --all

# 脱敏输出（用于分享或附在 Issue 中）
./bin/dos-doctor --host remote-dev --share
```

### 2. 应用配置到单台节点或全机群

```bash
# 演练（不修改系统）
./bin/dos-apply --role dev --dry-run

# 仅应用用户级配置（无需 sudo：t3code 限额、agent-display、pnpm）
./bin/dos-apply --role service --skip-system

# 批量向全机群同步用户级配置（如更新 agent-display 与限额）
./bin/dos-apply --all --skip-system

# 控制端安装多路 SSH 择路脚本到 ~/.ssh/ssh-route
./bin/dos-apply --install-ssh-route --skip-system

# 完整应用（用户级 + 系统级：Btrfs @tmp、禁休眠、Xvnc/OpenBox/xdotool、Snapper 限额）
./bin/dos-apply --role dev

# 可选：在需要降温且不用独显的笔记本上持久化禁用 NVIDIA 独显
./bin/dos-apply --role dev --disable-nvidia
```

### 3. 运行仓库自检测试

```bash
./tests/run-tests.sh
```

### 3. 按需开启隔离虚拟屏幕

```bash
agent-display start task1 1280x800          # 分配独立 :100..:139 屏幕（仅 localhost）
agent-display run task1 chromium ...        # 在独立屏幕内运行 GUI/浏览器
agent-display list                          # 查看当前活跃屏幕
agent-display stop task1                    # 用完即关（或 stop all）
```

## 安全约定

- 本仓库**严禁提交**任何私钥、Token、密码、公网/内网敏感 IP 或个人配置文件。
- 本地机群映射请放在 `fleet.env`（已在 `.gitignore` 中忽略）。
- 详细操作流程与 Agent 协作规范请见 [PLAYBOOK.md](PLAYBOOK.md)，已知故障排查见 [docs/known-catches.md](docs/known-catches.md)。

## License

[MITNC-1.1](LICENSE)（MIT + No Capture License，源码可用协议）。
