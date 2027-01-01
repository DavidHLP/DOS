# DOS Agent Playbook

本手册面向在控制端或目标节点上执行装机、转化、巡检与排障的编码智能体（Claude Code / Codex / T3 Code）。

## 路径 A：裸机全自动刷机（Dedicated Omarchy/Arch ISO）

**警告：该流程会清空目标机器上的整块内置磁盘。**

1. **收集参数并确认**：向用户确认 `DOS_HOSTNAME`、`DOS_ROLE`（`dev` / `service`）、`GITHUB_USER`（或 `SSH_KEYS_FILE`）、是否需要 `DOS_DISABLE_NVIDIA=1`（散热受限的独显笔记本）以及是否注入 Tailscale Auth Key。
2. **采集凭据（绝不落入仓库）**：引导用户运行 `./stick/secret.sh tailscale-authkey`（存至 `~/.config/dos/secrets/`，`0600`）。
3. **构建定制 ISO**：
   ```bash
   GITHUB_USER=<user> DOS_HOSTNAME=<name> DOS_ROLE=<dev|service> DOS_ERASE_DISK=yes \
     ./stick/build.sh
   ```
4. **写入 U 盘并逐字节校验**：`./stick/flash.sh stick/.cache/dos-*.iso`（必须经用户显式确认目标设备）。
5. **等待首次启动完成**：`./stick/wait.sh <name>` 直到输出 `ready: <address>`。
6. **激活屏幕 MCP 与 GitHub**：
   ```bash
   ./stick/desktop.sh <name>
   ./stick/github.sh <name>
   ./bin/dos-doctor --host <name> --role <dev|service> --smoke
   ```

## 路径 B：现有 Omarchy / Linux 节点原地转化为 DOS

1. **基线体检**：`./bin/dos-doctor --host <ssh-alias>`
2. **演练确认**：`./bin/dos-apply --host <ssh-alias> --role <role> --dedicated --dry-run`
3. **正式落地**：
   ```bash
   ./bin/dos-apply --host <ssh-alias> --role <role> --dedicated
   ./stick/desktop.sh <ssh-alias>
   ```
   - 若目标机仍保留 LUKS2 盘加密且未配 TPM2 自动解锁，先确认是否要去掉加密或接受崩溃自启后可能停在密码界面的行为。
   - 若为散热受限且无需独显的笔记本，追加 `--disable-nvidia`。
4. **验证回归**：`./bin/dos-doctor --host <ssh-alias> --role <role> --smoke`

## 严禁破坏远程连通性的红线

- 不重启正在承载会话的 `sshd`、`tailscaled`、`frpc` 或 `systemd-logind`。
- 调整 `t3code.service` 限额时通过 drop-in + `systemctl --user set-property --runtime` 热生效。
- 任何文件、日志、commit 中严禁出现私钥、Token、密码或私有中继地址（提交前务必跑 `./tests/check-no-secrets.sh`）。
