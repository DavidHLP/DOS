# DOS Agent Playbook

本手册面向在主机或远端节点上执行运维任务的编码智能体（Claude Code / Codex / T3 Code）。

## 核心原则

1. **先体检，再修改**：任何改动前先运行 `bin/dos-doctor` 记录基线状态。
2. **默认不动电源策略**：许多旧笔记本散热受限，除非用户明确要求，**不要**把 `power-saver` 改为 `performance`。
3. **LUKS2 机器禁启无人值守自动重启**：若根分区使用 `crypto_LUKS` 且无 TPM2/KVM 自动解锁，保持 `kernel.panic=0` 且不启用硬件看门狗强制重启，避免重启后卡死在密码界面失联。
4. **绝不泄露凭据**：任何配置、日志输出与 commit 不得包含私钥、密码、Token、邮箱或私有代理配置。
5. **不中断活跃远程通道**：严禁重启 `sshd`、`tailscaled`、`frpc` 或 `systemd-logind` 导致断连；对 `t3code.service` 调整资源限额时使用 drop-in + `systemctl --user set-property --runtime` 热生效，不粗暴重启服务。

## 新节点纳管流程

### 步骤 1：只读诊断

```bash
./bin/dos-doctor --host <ssh-host>
```

确认以下信息后再向用户汇报计划：
- 发行版、内核、默认 Shell（建议 `/usr/bin/bash`）
- 硬件规格（CPU / 内存 / GPU / 温度 / 电源档位）
- 存储布局（是否 Btrfs、是否 LUKS2、`/tmp` 是否在 `tmpfs`、`/boot` 剩余空间）
- 已运行的核心服务（如 `hindsight`、`t3code`、`tailscaled`、`frpc`）

### 步骤 2：确认角色与选项

根据机器定位选择角色：
- `service`：常驻记忆服务 / 网关 / 基础设施节点，`t3code.service` 使用严格内存上限（`MemoryHigh=10G`, `MemoryMax=12G`, `MemorySwapMax=4G`）。
- `dev`：重度并行编码节点，`t3code.service` 使用较高内存配额（`MemoryHigh=11G`, `MemoryMax=13G`, `MemorySwapMax=8G`），并按需评估是否启用 `--disable-nvidia` 降低笔记本待机发热。
- `vps`：云端轻量节点，跳过 Btrfs/Snapper/笔记本合盖项，仅保留安全与工具链基线。

### 步骤 3：先用户级，后系统级

```bash
# 1) 用户级（免 sudo，可立即热生效）
./bin/dos-apply --host <ssh-host> --role <role> --skip-system

# 2) 系统级（需用户授权 sudo，切勿在对话中索要明文密码）
./bin/dos-apply --host <ssh-host> --role <role>
```

说明：
- `/tmp` 迁出 `tmpfs` 到 Btrfs `@tmp` 子卷后，**不要热卸载正在使用的 `/tmp`**，等下次正常重启自动生效即可。
- 禁用 `sleep/suspend/hibernate` target 会立即生效；`logind` 配置在下次重启后生效。

### 步骤 4：回归验证

```bash
./bin/dos-doctor --host <ssh-host> --role <role>
```

逐项确认：
- 所有 `FAIL` 已清零
- `t3code.service` 仍为 `active` 且 cgroup 限额已生效
- 若为 `service` 节点，Docker 容器（如 `hindsight`）仍为 `healthy`
- 若安装了 `agent-display`，运行一次 `start -> run xdotool -> stop` 冒烟验证并确认无残留进程

## 日常巡检与故障排查

遇到异常（如 `/boot` 空间不足、Tailscale 掉线、RTX 2060 `WPR2` 报错发热、Btrfs `/tmp` 挂载冲突）时，按 [docs/known-catches.md](docs/known-catches.md) 中的 `Check` / `Do` 步骤执行。
