# DOS Known Catches & Runbook

面向人机共读的故障排障手册（每条包含 现象 / Check / Do）。

---

## 1. `/tmp` 挂载在 `tmpfs` 导致并行 Agent 吃爆内存

- **现象**：15–24 GiB 内存的节点并发跑多个构建/测试/浏览器任务时，内存迅速吃满并触发 swap 抖动或 OOM。
- **Check**：
  ```sh
  findmnt -no FSTYPE,SIZE,OPTIONS /tmp
  ```
  如果输出 `tmpfs`，说明 `/tmp` 正在占用内存。
- **Do（Btrfs 根分区，保留 Snapper 快照隔离）**：
  1. 在 Btrfs 顶层（`subvolid=5`）创建独立子卷 `@tmp` 并设置 `chmod 1777`。
  2. 在 `/etc/fstab` 添加 `subvol=/@tmp` 挂载项（**切勿 `systemctl mask tmp.mount`**，否则会屏蔽 `systemd-fstab-generator` 生成的 `/tmp` 挂载单元，导致 `/tmp` 回落到根子卷 `@` 并污染 Snapper 快照）。
  3. 写入 `/etc/tmpfiles.d/10-tmp-clean.conf`（`D! /tmp 1777 root root 7d`）并执行 `sudo systemctl daemon-reload`。
  4. 下次正常重启生效（不要热卸载正在被 `dbus`/`Xvfb`/`t3code` 使用的 `/tmp`）。

---

## 2. NVIDIA Turing Mobile（如 RTX 2060 `TU106M`）热重启后失效且卡在 `D0` 白白发热

- **现象**：`nvidia-smi` 报 `No devices were found`，但 PCI 设备停在 `D0 active`、待机温度偏高。
- **Check**：
  ```sh
  sudo journalctl -b -k | grep -iE 'WPR2|RmInitAdapter|01:00\.0'
  cat /sys/bus/pci/devices/0000:00:01.1/power_state
  ```
  若日志出现 `unexpected WPR2 already up, cannot proceed with booting GSP`，说明 Turing GSP 在热重启后进入异常状态。
- **Do（选项 A：仍需使用独显）**：
  对机器执行一次**彻底冷关机断电 10 秒再开机**（不能只执行 `reboot`）以清空 WPR2。
- **Do（选项 B：无需独显，彻底降温）**：
  执行 `./bin/dos-apply --role dev --disable-nvidia`，完成 4 处持久化配置（`modprobe` 黑名单、`mkinitcpio` 末端过滤 `zz-disable-nvidia.conf`、Limine 内核参数 `module_blacklist`、udev 开机移除 `0x10de` PCI 设备并启用 `0000:00:01.1` `power/control=auto`）并重建 UKI。验证根端口进入 `D3cold`：
  ```sh
  cat /sys/bus/pci/devices/0000:00:01.1/firmware_node/real_power_state
  # 期望输出: D3cold
  ```

---

## 3. `/boot` 分区快满（Limine + Snapper 历史 UKI 堆积）

- **现象**：`df -h /boot` 超过 75%～85%，后续内核升级或 `limine-update` 容易因空间不足失败。
- **Check**：
  ```sh
  df -h /boot
  sudo snapper list
  sudo du -sh /boot/*
  ```
- **Do**：
  将 `/etc/snapper/configs/root` 中的 `NUMBER_LIMIT` 与 `NUMBER_LIMIT_IMPORTANT` 收紧至 `3`，删除过旧快照后同步 Limine：
  ```sh
  sudo snapper delete <old_ids...>
  sudo limine-snapper-sync
  df -h /boot
  ```

---

## 4. LUKS2 全盘加密机器不可盲开 `kernel.panic` 自动重启或硬件看门狗

- **现象**：照搬无加密主机配置开启 `kernel.panic=10` 或看门狗自动重启后，机器一旦触发重启就会停在 LUKS 密码解锁界面，远程彻底失联。
- **Check**：
  ```sh
  lsblk -o NAME,FSTYPE,MOUNTPOINTS | grep -i luks
  sysctl -n kernel.panic
  ```
- **Do**：
  在没有 TPM2 自动解锁或远程 KVM 之前，保持 `kernel.panic=0`，仅屏蔽 `sleep/suspend/hibernate/hybrid-sleep` target 与合盖休眠来提高在线率。

---

## 5. Tailscale 节点 180 天密钥过期导致远程失联

- **现象**：节点运行满 180 天后从 Tailnet 掉线（所幸有双 FRP 备份仍可 SSH 救回）。
- **Check**：
  ```sh
  tailscale status --json | jq -r '.Self.KeyExpiry'
  ```
  `null` 表示永不过期；若返回日期，将在该时间点过期。
- **Do**：
  登录 Tailscale Admin Console，在对应机器菜单中选择 **Disable key expiry**。

---

## 6. 散热受限笔记本勿盲目切换 `performance` 电源档位

- **现象**：旧笔记本或散热较差的机型在插电满载时容易高温降频或风扇狂转。
- **Check**：
  ```sh
  powerprofilesctl get
  for h in /sys/class/hwmon/hwmon*; do [ -r "$h/temp1_input" ] && echo "$(cat $h/name): $(($(cat $h/temp1_input)/1000))C"; done
  ```
- **Do**：
  DOS 默认不修改 `powerprofilesctl`，保持主机当前散热策略（如 `power-saver`）。如需提速，先确保独显已 `D3cold` 断电与风道通畅，再由用户显式切换。
