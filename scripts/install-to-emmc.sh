#!/bin/sh
# 在已刷好 OpenWrt（带第三方 U-Boot / 2G GPT 分区表）的亚瑟 AX1800 Pro 上执行：
#   sh install-to-emmc.sh /path/to/inextos-kernel.itb /path/to/inextos-rootfs.ext4.xz
# 把 iNextOS 内核写到 HLOS/HLOS_1 (p16/p17)，rootfs 写到 rootfs (p18)。
set -eu

KERNEL="${1:-/tmp/inextos-kernel.itb}"
ROOTFS="${2:-/tmp/inextos-rootfs.ext4.xz}"

[ "$(id -u)" = "0" ] || { echo "请用 root 执行"; exit 1; }
[ -f "$KERNEL" ] || { echo "找不到内核: $KERNEL"; exit 1; }
[ -f "$ROOTFS" ] || { echo "找不到 rootfs: $ROOTFS"; exit 1; }

dev_size() { cat "/sys/class/block/$1/size" 2>/dev/null || echo 0; }

for p in mmcblk0p15 mmcblk0p16 mmcblk0p17 mmcblk0p18; do
  [ -b "/dev/$p" ] || { echo "缺少分区 /dev/$p，请确认 GPT 是 AX1800Pro 2G rootfs 模板"; exit 1; }
done

KSIZE=$(wc -c < "$KERNEL")
for p in mmcblk0p16 mmcblk0p17; do
  PSZ=$(( $(dev_size "$p") * 512 ))
  echo "$p 大小: $PSZ bytes, 内核: $KSIZE bytes"
  [ "$PSZ" -ge "$KSIZE" ] || { echo "错误: $p 分区小于内核文件，先确认 GPT/内核槽大小"; exit 1; }
done

RSZ=$(( $(dev_size mmcblk0p18) * 512 ))
echo "mmcblk0p18 rootfs 分区大小: $RSZ bytes"
if [ "$RSZ" -lt $((1800 * 1024 * 1024)) ]; then
  echo "错误: rootfs 分区小于 1800MiB，请先刷 gpt-AX1800Pro-rootfs2048M.bin"; exit 1
fi

echo "== 写内核到 p16 + p17 =="
dd if="$KERNEL" of=/dev/mmcblk0p16 bs=4M conv=fsync
dd if="$KERNEL" of=/dev/mmcblk0p17 bs=4M conv=fsync

echo "== 写 rootfs 到 p18 =="
case "$ROOTFS" in
  *.xz)
    command -v xz >/dev/null 2>&1 || { echo "缺少 xz，请先 opkg/apk 安装 xz-utils 或在电脑解压后传 rootfs.ext4"; exit 1; }
    xz -dc "$ROOTFS" | dd of=/dev/mmcblk0p18 bs=4M conv=fsync
    ;;
  *)
    dd if="$ROOTFS" of=/dev/mmcblk0p18 bs=4M conv=fsync
    ;;
esac

sync
echo "写入完成，3 秒后重启；首次启动 iNextOS 需要 1-3 分钟。"
sleep 3
reboot