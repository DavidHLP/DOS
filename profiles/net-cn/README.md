# `profiles/net-cn/` — 多通道高可用远程访问与无头代理模板

面向国内复杂网络环境设计的三层冗余 SSH 访问 + 无头节点代理模板（全部脱敏，不含密钥或真实地址）：

1. **主通道（Tailscale）**：直连内网虚拟网卡 `tailscale0`，低延迟。
2. **备通道 A（FRP STCP 本地访客端口）**：通过本机 `127.0.0.1:<visitor_port>` 转发，不暴露公网端口。
3. **备通道 B（FRP 公网中继端口）**：当 Tailnet 与 STCP 同时异常时的兜底 SSH 入口。
4. **自动择路（`ssh-route`）**：按顺序探测上述通道并校验 `SSH-` Banner，找到首个活通道后通过 `ProxyUseFdpass` 交给 OpenSSH 完成正常主机密钥校验；首跳绑定 `tailscale0`，防止断网时 Tailnet 地址泄漏到默认路由。
5. **无头代理（`headless-vpn.service.template`）**：在无桌面环境下通过 `Xvfb` 托管 Clash Verge 等客户端，保证节点访问外部 API / GitHub 稳定。

## 文件说明

- `ssh-route`：控制端多路 SSH 择路脚本，可执行 `./bin/dos-apply --install-ssh-route` 安装到 `~/.ssh/ssh-route`。
- `ssh-config.example`：控制端 `~/.ssh/config` 参考片段。
- `frpc-primary.service.template` / `frpc-stcp.service.template`：远端节点 systemd 用户服务模板（`UMask=0077`）。
- `frpc-stcp.toml.example`：FRP STCP 配置文件占位模板（真实配置放节点 `~/.config/frp/`，权限 `0600`，切勿入库）。
- `headless-vpn.service.template`：无头 VPN 客户端 user unit 模板。
