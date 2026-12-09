#!/usr/bin/env bash
# ZSpace eMMC write fix — uninstall / rollback
# Restores Redis AOF from the .bak made by install.sh and removes the tmpfs service.
# After running, reboot once and the NAS is fully back to stock behaviour.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "请用 root 权限运行（sudo ./uninstall.sh）。" >&2
  exit 1
fi

echo "==> 停止并删除 zmusic-tmpfs.service"
systemctl disable --now zmusic-tmpfs.service || true
umount /zspace/applications/logs/zmusicv2 || true
rm -f /etc/systemd/system/zmusic-tmpfs.service
systemctl daemon-reload

if [ -f /zspace/applications/services/redis/redis.conf.bak ]; then
  echo "==> 从备份恢复 Redis 配置（appendonly 改回 yes）"
  cp /zspace/applications/services/redis/redis.conf.bak /zspace/applications/services/redis/redis.conf
  /zspace/applications/services/redis/restart.sh || true
else
  echo "未找到 redis.conf.bak：Redis 配置未改动（或需手动把 appendonly 改回 yes）。"
fi

echo "==> 已还原。重启一次 NAS 即完全恢复原状。"
