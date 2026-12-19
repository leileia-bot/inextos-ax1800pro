#!/bin/sh
# 在已刷好 OpenWrt（带第三方 U-Boot）的亚瑟 AX1800 Pro 上执行：
#   sh install-to-emmc.sh /path/to/inextos-kernel.itb /path/to/inextos-rootfs.ext4.xz
# 内核写入主内核槽 HLOS (p16)；rootfs 写入大容量 UserData 分区 (p27)，会自动清空 p27 原有数据。
set -eu

KERNEL="${1:-/tmp/inextos-kernel.itb}"
ROOTFS="${2:-/tmp/inextos-rootfs-ax1800pro.ext4.xz}"

[ "$(id -u)" = "0" ] || { echo "请用 root 执行"; exit 1; }
[ -f "$KERNEL" ] || { echo "找不到内核: $KERNEL"; exit 1; }
[ -f "$ROOTFS" ] || { echo "找不到 rootfs: $ROOTFS"; exit 1; }

dev_size() { cat "/sys/class/block/$1/size" 2>/dev/null || echo 0; }

for p in mmcblk0p15 mmcblk0p16 mmcblk0p27; do
  [ -b "/dev/$p" ] || { echo "缺少分区 /dev/$p，请确认存在 p27 UserData 大分区"; exit 1; }
done

if grep -q '^/dev/mmcblk0p27 ' /proc/mounts; then
  echo "错误: /dev/mmcblk0p27 已挂载，请先 umount /dev/mmcblk0p27 再执行"; exit 1
fi

KSIZE=$(wc -c < "$KERNEL")
PSZ16=$(( $(dev_size mmcblk0p16) * 512 ))
echo "mmcblk0p16 大小: $PSZ16 bytes, 内核: $KSIZE bytes"
[ "$PSZ16" -ge "$KSIZE" ] || { echo "错误: mmcblk0p16 主内核槽小于内核文件"; exit 1; }

if [ -b /dev/mmcblk0p17 ]; then
  PSZ17=$(( $(dev_size mmcblk0p17) * 512 ))
  echo "mmcblk0p17 大小: $PSZ17 bytes"
fi

RSZ=$(( $(dev_size mmcblk0p27) * 512 ))
echo "mmcblk0p27 rootfs 分区大小: $RSZ bytes"
if [ "$RSZ" -lt $((1800 * 1024 * 1024)) ]; then
  echo "错误: p27 分区小于 1800MiB，无法安装 rootfs"; exit 1
fi

echo "警告: 即将清空 /dev/mmcblk0p27 上原有数据，并把 iNextOS rootfs 写入该分区"
echo "== 写内核到 p16（主内核槽）=="
dd if="$KERNEL" of=/dev/mmcblk0p16 bs=4M conv=fsync

if [ -b /dev/mmcblk0p17 ]; then
  PSZ17=$(( $(dev_size mmcblk0p17) * 512 ))
  if [ "$PSZ17" -ge "$KSIZE" ]; then
    echo "== p17 空间足够，同步写入内核 =="
    dd if="$KERNEL" of=/dev/mmcblk0p17 bs=4M conv=fsync
  else
    echo "== p17 仅 ${PSZ17} bytes，小于内核 ${KSIZE} bytes，跳过（保留原备份槽）=="
  fi
fi

echo "== 写 rootfs 到 p27 =="
case "$ROOTFS" in
  *.xz)
    command -v xz >/dev/null 2>&1 || { echo "缺少 xz，请先 apk add xz 或在电脑解压后传 rootfs.ext4"; exit 1; }
    xz -dc "$ROOTFS" | dd of=/dev/mmcblk0p27 bs=4M conv=fsync
    ;;
  *)
    dd if="$ROOTFS" of=/dev/mmcblk0p27 bs=4M conv=fsync
    ;;
esac

sync
echo "写入完成，3 秒后重启；首次启动会自动把 rootfs 扩展到整个 p27，并初始化 iNextOS。"
sleep 3
reboot
