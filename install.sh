#!/usr/bin/env bash
# ZSpace eMMC write fix — installer
# Applies both verified fixes:
#   1. Turn off built-in Redis AOF persistence (appendonly no)
#   2. Mount zmusicv2 logs to tmpfs via a delayed systemd service
# Run on the ZSpace NAS as root (via SSH). Read README.md first.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "请用 root 权限运行（sudo ./install.sh）。" >&2
  exit 1
fi

if [ ! -f /zspace/applications/services/redis/redis.conf ]; then
  echo "未找到 /zspace/applications/services/redis/redis.conf：这不是极空间设备，请勿运行。" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "==> [1/2] 关闭 Redis AOF 实时落盘"
cp -n /zspace/applications/services/redis/redis.conf /zspace/applications/services/redis/redis.conf.bak || true
sed -i 's/^[[:space:]]*appendonly[[:space:]].*/appendonly no/' /zspace/applications/services/redis/redis.conf
/zspace/applications/services/redis/restart.sh || true
grep appendonly /zspace/applications/services/redis/redis.conf

echo "==> [2/2] 安装 zmusic-tmpfs.service（zmusicv2 日志进内存盘）"
cp "$SCRIPT_DIR/zmusic-tmpfs.service" /etc/systemd/system/zmusic-tmpfs.service
systemctl daemon-reload
systemctl enable zmusic-tmpfs.service
systemctl start zmusic-tmpfs.service || true

echo "==> 完成。建议跑一次 5 秒分区写入测速验证效果："
cat <<'EOF'
a1=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p3/stat); b1=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p4/stat); c1=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p5/stat); sleep 5; a2=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p3/stat); b2=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p4/stat); c2=$(awk '{print $7}' /sys/block/mmcblk0/mmcblk0p5/stat); echo "p3(/): $(((a2-a1)/2))KB | p4(/zspace): $(((b2-b1)/2))KB | p5(logs): $(((c2-c1)/2))KB"
EOF
