#!/bin/sh
# 在普通 OpenWrt 维护系统（SSH）中执行，不再用于 OpenWrt initramfs。
# 前提：已用 U-Boot Web 刷入 repartition/gpt.bin（p27=3GiB download，p28=224.48GiB rootfs）。
# 用法: sh install-to-emmc.sh /mnt/p27/inextos-kernel.itb /mnt/p27/inextos-rootfs-ax1800pro.ext4.xz
# 可选环境变量 EXPECT_ROOTFS_SHA256 校验 rootfs.xz；脚本不自动 reboot。
set -eu

KERNEL="${1:-/mnt/p27/inextos-kernel.itb}"
ROOTFS="${2:-/mnt/p27/inextos-rootfs-ax1800pro.ext4.xz}"
P27_START=6273024
P27_SIZE=6291456
P28_START=12566528
P28_SIZE=470761439
DISK_SECTORS=483328000
GPT_BACKUP_SHA=f247f4ff5717dc09f58caf845d82a10adbc1564adb9a9d72bf5bfbd85536d9fc

dev_size() { cat "/sys/class/block/$1/size" 2>/dev/null || echo 0; }
dev_start() { cat "/sys/class/block/$1/start" 2>/dev/null || echo 0; }

[ "$(id -u)" = "0" ] || { echo "请用 root 执行"; exit 1; }
[ -b /dev/mmcblk0p16 ] && [ -b /dev/mmcblk0p27 ] && [ -b /dev/mmcblk0p28 ] || {
  echo "错误: 缺少 p16/p27/p28，请确认 U-Boot 已刷入新 GPT"; exit 1; }
[ "$(cat /sys/class/block/mmcblk0/size 2>/dev/null)" = "$DISK_SECTORS" ] || {
  echo "错误: eMMC 总扇区不是 $DISK_SECTORS，拒绝写入"; exit 1; }
[ "$(dev_start mmcblk0p27)" = "$P27_START" ] && [ "$(dev_size mmcblk0p27)" = "$P27_SIZE" ] || {
  echo "错误: p27 不是 3GiB 下载分区（start=$(dev_start mmcblk0p27) size=$(dev_size mmcblk0p27)），请先用 U-Boot 刷 gpt.bin"; exit 1; }
[ "$(dev_start mmcblk0p28)" = "$P28_START" ] && [ "$(dev_size mmcblk0p28)" = "$P28_SIZE" ] || {
  echo "错误: p28 不是 224.48GiB rootfs 分区（start=$(dev_start mmcblk0p28) size=$(dev_size mmcblk0p28)），请先用 U-Boot 刷 gpt.bin"; exit 1; }
if grep -q '^/dev/mmcblk0p28 ' /proc/mounts; then
  echo "错误: p28 已挂载，不能从正在运行的 p28 覆盖自己；请在普通 OpenWrt 维护系统中执行"; exit 1
fi

# 可选：写入盘尾备份 GPT
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
for b in "$SCRIPT_DIR/gpt-backup.bin" /mnt/p27/gpt-backup.bin /tmp/gpt-backup.bin; do
  if [ -f "$b" ]; then
    echo "$GPT_BACKUP_SHA  $b" | sha256sum -c - || { echo "错误: gpt-backup.bin SHA256 不匹配"; exit 1; }
    echo "== 写盘尾备份 GPT =="
    dd if="$b" of=/dev/mmcblk0 bs=512 seek=$((DISK_SECTORS - 33)) conv=fsync
    break
  fi
done

[ -f "$KERNEL" ] || { echo "找不到内核: $KERNEL"; exit 1; }
[ -f "$ROOTFS" ] || { echo "找不到 rootfs: $ROOTFS"; exit 1; }
KSIZE=$(wc -c < "$KERNEL")
PSZ16=$(( $(dev_size mmcblk0p16) * 512 ))
echo "p16=$PSZ16 bytes, kernel=$KSIZE bytes"
[ "$PSZ16" -ge "$KSIZE" ] || { echo "错误: p16 小于内核"; exit 1; }

if [ -n "${EXPECT_ROOTFS_SHA256:-}" ]; then
  ACTUAL=$(sha256sum "$ROOTFS" | awk '{print $1}')
  echo "rootfs.xz SHA256: $ACTUAL"
  [ "$ACTUAL" = "$EXPECT_ROOTFS_SHA256" ] || { echo "错误: rootfs SHA256 不匹配"; exit 1; }
  echo "ROOTFS SHA256 OK"
fi

echo "== 写内核到 p16 =="
dd if="$KERNEL" of=/dev/mmcblk0p16 bs=4M conv=fsync
if [ -b /dev/mmcblk0p17 ]; then
  PSZ17=$(( $(dev_size mmcblk0p17) * 512 ))
  if [ "$PSZ17" -ge "$KSIZE" ]; then
    echo "== 同步写入内核到 p17 =="
    dd if="$KERNEL" of=/dev/mmcblk0p17 bs=4M conv=fsync
  else
    echo "== p17 ${PSZ17} bytes 小于内核 ${KSIZE} bytes，跳过 =="
  fi
fi

echo "== 写 rootfs 到 p28（约224.48GiB）=="
case "$ROOTFS" in
  *.xz) command -v xz >/dev/null 2>&1 || { echo "缺少 xz，请先 apk add xz"; exit 1; }; xz -dc "$ROOTFS" | dd of=/dev/mmcblk0p28 bs=4M conv=fsync ;;
  *) dd if="$ROOTFS" of=/dev/mmcblk0p28 bs=4M conv=fsync ;;
esac
sync
echo "写入完成，未自动重启，请手动执行 reboot。首次启动会把 p28 扩展到约224.48GiB，并挂载 p27 下载分区到 /downloads。"
