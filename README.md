# 极空间 eMMC 写入优化 / ZSpace eMMC Write Fix

[中文](#中文) | [English](#english)

---

<a id="中文"></a>
## 中文

### 问题：主板焊死的 eMMC 被偷偷写坏

极空间 NAS 的系统盘是一块焊死在主板上的 eMMC（Z4Pro 为 32GB），坏了只能换主板。
实测发现，即便用户数据都存在硬盘上，系统后台仍在每天往 eMMC 写数 GB 甚至十几 GB：

| 元凶 | 位置 | 实测写入量 |
|---|---|---|
| 内置 Redis 开了 AOF 实时落盘（`appendonly yes`） | p4 分区（`/zspace`） | 5 秒 700–900KB，折合每天 **12–16GB** |
| 极音乐 `zmusicv2` 全局文件监听刷日志 | p5 分区（`/zspace/applications/logs`） | 单日**数百 MB** |

一块 32GB 消费级 eMMC 的标称总写入寿命只有约 1.8–3.6TB。按每天 5–10GB 算，一年就能吃掉剩下的全部或大半寿命。作者自己的 Z4Pro 健康度实测已消耗 **40%–50%**。

### 本仓库做什么

两处改动，不动 `/etc/fstab`、不动内核、不动引导分区：

1. **关闭 Redis AOF**：把 `/zspace/applications/services/redis/redis.conf` 里的 `appendonly` 改成 `no` 并平滑重启 Redis。代价仅为 NAS 突然断电时可能丢失最后几分钟的临时服务状态缓存，不影响任何硬盘数据和 Docker 容器。
2. **把 `zmusicv2` 日志挂进内存盘**：`zmusic-tmpfs.service` 在开机 30 秒后把 `/zspace/applications/logs/zmusicv2` 挂载为 256M tmpfs，并重启 `zmusicv2` 让它重新打开日志句柄。

### 实测效果（Z4Pro，5 秒分区写入采样）

| 分区 | 修复前 | 修复后 |
|---|---|---|
| p3（`/`） | — | 0.00 KB/s |
| p4（`/zspace`） | 约 900 KB/s | **0.00 KB/s** |
| p5（logs） | — | 14.40 KB/s |

eMMC 健康度：`life_time` 0x05 0x05（已消耗约 40%–50%），`pre_eol_info` 0x01（正常）。

### 先自查你的机器

在极空间客户端开启 SSH（仅限局域网），连上后执行：

```bash
cat /sys/block/mmcblk0/device/life_time && cat /sys/block/mmcblk0/device/pre_eol_info
```

`life_time` 0x01–0x03 为健康（0%–30%），0x04–0x07 为偏快（30%–70%，建议止血），0x08–0x0A 为接近寿命终点（70%–100%）。

分分区测 5 秒实时写入量：

```bash
a1=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p3/stat); b1=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p4/stat); c1=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p5/stat); sleep 5; a2=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p3/stat); b2=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p4/stat); c2=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p5/stat); echo "p3(/): $(((a2-a1)/2))KB | p4(/zspace): $(((b2-b1)/2))KB | p5(logs): $(((c2-c1)/2))KB"
```

正常待机下三个分区都应在 0–几十 KB 以内；p4 或 p5 达到几百 KB 就说明需要止血。

### 安装

```bash
git clone https://github.com/dearlay/zspace-emmc-fix.git
cd zspace-emmc-fix
sudo ./install.sh
```

`install.sh` 会先备份 `redis.conf`（`.bak`），再执行上面两步，最后提示你跑一次 5 秒测速验证。

手动安装也可以：按上面两步自己执行命令，再把 `zmusic-tmpfs.service` 拷到 `/etc/systemd/system/`，执行 `systemctl daemon-reload && systemctl enable zmusic-tmpfs.service`。

### 还原

```bash
sudo ./uninstall.sh
```

还原 Redis 配置（从 `.bak` 恢复）、停用并删除 tmpfs 服务，重启一次即完全恢复原状。

### 注意事项

- **开 SSH 会失去极空间软件部分的售后与技术支持**（官方提示；后续如需官方支持可联系售后恢复系统）。确认无误后请关闭 SSH。
- **切勿直接改 `/etc/fstab` 把日志挂到数据盘**：极空间数据盘开机挂载较晚，写进 fstab 极易导致系统卡死无法开机。本方案用延迟挂载的 systemd 服务规避了这个问题。
- **固件升级可能还原改动**：极空间 OTA 大版本升级可能把 `redis.conf` 覆盖回 `appendonly yes`，升级后请重新跑一次 5 秒测速确认。
- **断电会丢内存盘里的日志**：tmpfs 里的 `zmusicv2` 历史日志在断电/重启后丢失，只影响排错，不影响业务；重启后 30 秒自动重新挂载。
- **仅适用于极空间**：路径（`/zspace/...`、`zmusicv2`）是极空间专属的，其他品牌 NAS 不能直接用。通用多品牌版正在规划中。
- 本补丁只能**预防继续磨损**，已经消耗掉的 eMMC 寿命回不来；已经出现 I/O 报错的物理损坏只能走售后换主板。
- 使用风险自担，操作前建议先备份重要数据。

### 背景

- 详细分析与图文指南见小红书帖子：https://www.rednote.com/discovery/item/6b118158000000001b004338
- 在 Z4Pro 上实测验证；理论上适用于路径相同的其他极空间机型，使用前请先确认路径存在。

---

<a id="english"></a>
## English

### Problem: the soldered-on eMMC is being worn out by hidden writes

ZSpace NAS boots from an eMMC soldered to the mainboard (32GB on the Z4Pro) — if it dies, the whole board must be replaced.
Even though user data lives on hard drives, system services were writing several GB per day to the eMMC:

| Culprit | Location | Measured write rate |
|---|---|---|
| Built-in Redis with AOF persistence (`appendonly yes`) | p4 (`/zspace`) | 700–900KB per 5s, i.e. **12–16GB/day** |
| `zmusicv2` (built-in music app) global file-event logging | p5 (`/zspace/applications/logs`) | **hundreds of MB/day** |

A 32GB consumer eMMC is rated for only ~1.8–3.6TB of total writes. At 5–10GB/day, a year of this eats most or all of its remaining life. The author's own Z4Pro had already consumed **40%–50%** of its rated life.

### What this repo does

Two changes. No `/etc/fstab` edits, no kernel or bootloader changes:

1. **Turn off Redis AOF**: set `appendonly no` in `/zspace/applications/services/redis/redis.conf` and gracefully restart Redis. Worst case on sudden power loss is losing a few minutes of temporary service-state cache; no user data or Docker containers are affected.
2. **Move `zmusicv2` logs to tmpfs**: `zmusic-tmpfs.service` mounts `/zspace/applications/logs/zmusicv2` as a 256M tmpfs 30 seconds after boot, then restarts `zmusicv2` so it reopens its log handles.

### Verified results (Z4Pro, 5-second per-partition sampling)

| Partition | Before | After |
|---|---|---|
| p3 (`/`) | — | 0.00 KB/s |
| p4 (`/zspace`) | ~900 KB/s | **0.00 KB/s** |
| p5 (logs) | — | 14.40 KB/s |

eMMC health: `life_time` 0x05 0x05 (~40%–50% consumed), `pre_eol_info` 0x01 (normal).

### Check your own machine first

Enable SSH in the ZSpace client (LAN only), connect, and run:

```bash
cat /sys/block/mmcblk0/device/life_time && cat /sys/block/mmcblk0/device/pre_eol_info
```

`life_time` 0x01–0x03 is healthy (0%–30%), 0x04–0x07 is wearing fast (30%–70%, fix recommended), 0x08–0x0A is near end of life (70%–100%).

### Install

```bash
git clone https://github.com/dearlay/zspace-emmc-fix.git
cd zspace-emmc-fix
sudo ./install.sh
```

`install.sh` backs up `redis.conf` (`.bak`) first, applies both fixes, then asks you to re-run the 5-second write test to verify.

### Roll back

```bash
sudo ./uninstall.sh
```

Restores the Redis config from backup, disables and removes the tmpfs service; reboot once and the NAS is fully back to stock behaviour.

### Caveats

- **Enabling SSH voids ZSpace software support** (per the official notice; contact support for a system restore if you need official help later). Turn SSH off when done.
- **Do NOT edit `/etc/fstab` to move logs to a data disk**: ZSpace data disks mount late at boot, and an fstab entry can easily leave the system unbootable. This fix uses a delayed systemd service instead.
- **Firmware updates may revert the change**: a major OTA update can overwrite `redis.conf` back to `appendonly yes`; re-run the 5-second test after updates.
- **Power loss discards tmpfs logs**: only affects troubleshooting, not your data; the mount is recreated 30 seconds after every reboot.
- **ZSpace only**: paths (`/zspace/...`, `zmusicv2`) are ZSpace-specific. A generic multi-brand version is planned.
- This only **prevents further wear**; consumed eMMC life cannot be recovered, and physically damaged eMMC (I/O errors) can only be fixed by a board replacement.
- Use at your own risk; back up important data first.

### Background

- Full write-up (Chinese, with screenshots): https://www.rednote.com/discovery/item/6b118158000000001b004338
- Verified on Z4Pro; should apply to other ZSpace models with the same paths — confirm the paths exist first.

## License

MIT — see [LICENSE](LICENSE).
