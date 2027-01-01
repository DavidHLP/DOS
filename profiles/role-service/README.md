# `profiles/role-service/` — 常驻核心服务节点

适用于运行记忆服务（Hindsight）、检索服务（Meilisearch）、本地网关（Magpie）和反向隧道的常驻主机。

## 设计原则

- **服务优先，Agent 限流**：通过 `t3code-limits.conf` 将 `t3code.service` 限制在 `MemoryHigh=10G / MemoryMax=12G / MemorySwapMax=4G`，确保并发 Agent 任务绝不挤垮常驻服务。
- **仅监听回环地址**：所有内部服务端口默认绑定 `127.0.0.1`，通过 SSH 转发或 Tailscale 内部访问。
- **数据持久化与健康检查**：核心容器启用 `restart: unless-stopped` 与 healthcheck，并纳入 `dos-doctor` 巡检。
