#!/bin/sh
# AX1800 Pro /dev/mmcblk0 自动大分区 + 刷机脚本（在 OpenWrt initramfs 内执行）
# 用法:
#   sh install-to-emmc.sh /path/inextos-kernel.itb \
#      http://.../inextos-rootfs-ax1800pro.ext4.xz \
#      [gpt-primary.bin] [gpt-backup.bin]
# rootfs 参数可以是本地文件，也可以是 http(s) URL（流式解压写盘，不占 RAM）。
# 可选环境变量 EXPECT_ROOTFS_SHA256 用于校验下载的 rootfs .xz。
#
# 分区变更（只改 p27 并把空出的空间建成 p28，p1~p26 原样保留）:
#   p27 UserData: 原 6273024..483325952 → 新 470745088..483327966 (约 6GiB，盘尾)
#   p28 software: 新增 6273024..470743039 (约 221.48GiB，首次启动由系统自动 ext4 并挂载 /software)
# 该脚本不会自动 reboot。
set -eu

DISK=/dev/mmcblk0
DISK_SYS=/sys/class/block/mmcblk0
GPT_PRIMARY_SHA=ae40d47eabf3a31ac84d2a5982491766a59fd0bc038ab6012bf97212ecf61792
GPT_BACKUP_SHA=e738acd3b372a3ed94400e4b297f993f707a91170d321c530037c6ed9b553bdf
EXPECT_DISK_SECTORS=483328000
P27_OLD_START=6273024
P27_NEW_START=470745088
P27_NEW_SIZE=12582879
P28_NEW_START=6273024
P28_NEW_SIZE=464470016

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
KERNEL="${1:-/tmp/inextos-kernel.itb}"
ROOTFS="${2:-/tmp/inextos-rootfs-ax1800pro.ext4.xz}"
GPT_PRIMARY="${3:-$SCRIPT_DIR/gpt-primary.bin}"
GPT_BACKUP="${4:-$SCRIPT_DIR/gpt-backup.bin}"
[ -f "$GPT_PRIMARY" ] || GPT_PRIMARY="/tmp/gpt-primary.bin"
[ -f "$GPT_BACKUP" ] || GPT_BACKUP="/tmp/gpt-backup.bin"

[ "$(id -u)" = "0" ] || { echo "请用 root 执行"; exit 1; }

dev_size() { cat "/sys/class/block/$1/size" 2>/dev/null || echo 0; }
dev_start() { cat "/sys/class/block/$1/start" 2>/dev/null || echo 0; }

# ---------- 基础安全检查 ----------
[ -b "$DISK" ] || { echo "错误: 找不到 $DISK"; exit 1; }
CUR_SECTORS=$(cat "$DISK_SYS/size" 2>/dev/null || echo 0)
echo "eMMC 总扇区: $CUR_SECTORS (期望 $EXPECT_DISK_SECTORS，512B/扇区)"
if [ "$CUR_SECTORS" != "$EXPECT_DISK_SECTORS" ]; then
  echo "错误: eMMC 容量与 GPT 文件不匹配，拒绝写入（防止砖机）"; exit 1
fi

if grep -qE "^/dev/mmcblk0p(18|19|20|21|22|23|24|25|26|27|28) " /proc/mounts; then
  echo "错误: 目标分区仍有挂载，请在 initramfs 中卸载后再执行"; exit 1
fi

echo "== 校验 GPT 文件 =="
[ -f "$GPT_PRIMARY" ] || { echo "错误: 找不到 $GPT_PRIMARY（请从 Release 下载 gpt-primary.bin）"; exit 1; }
[ -f "$GPT_BACKUP" ] || { echo "错误: 找不到 $GPT_BACKUP（请从 Release 下载 gpt-backup.bin）"; exit 1; }
echo "$GPT_PRIMARY_SHA  $GPT_PRIMARY" | sha256sum -c - || { echo "错误: gpt-primary.bin SHA256 不匹配"; exit 1; }
echo "$GPT_BACKUP_SHA  $GPT_BACKUP" | sha256sum -c - || { echo "错误: gpt-backup.bin SHA256 不匹配"; exit 1; }
[ "$(wc -c < "$GPT_PRIMARY")" = "17408" ] || { echo "错误: gpt-primary.bin 大小不是 17408"; exit 1; }
[ "$(wc -c < "$GPT_BACKUP")" = "16896" ] || { echo "错误: gpt-backup.bin 大小不是 16896"; exit 1; }

# ---------- 内核准备 ----------
case "$KERNEL" in
  http://*|https://*)
    echo "== 下载内核 =="
    curl -fL "$KERNEL" -o /tmp/inextos-kernel.itb
    KERNEL=/tmp/inextos-kernel.itb ;;
esac
[ -f "$KERNEL" ] || { echo "找不到内核: $KERNEL"; exit 1; }
KSIZE=$(wc -c < "$KERNEL")
PSZ16=$(( $(dev_size mmcblk0p16) * 512 ))
echo "mmcblk0p16 大小: $PSZ16 bytes, 内核: $KSIZE bytes"
[ "$PSZ16" -ge "$KSIZE" ] || { echo "错误: p16 主内核槽小于内核文件"; exit 1; }

# ---------- 判断分区状态 ----------
P27_START=$(dev_start mmcblk0p27)
P27_SIZE=$(dev_size mmcblk0p27)
P28_START=$(dev_start mmcblk0p28)
P28_SIZE=$(dev_size mmcblk0p28)
echo "当前 p27: start=$P27_START size=$P27_SIZE ; p28: start=$P28_START size=$P28_SIZE"

NEED_GPT=0
if [ "$P27_START" = "$P27_NEW_START" ] && [ "$P27_SIZE" = "$P27_NEW_SIZE" ]; then
  if [ "$P28_START" = "$P28_NEW_START" ] && [ "$P28_SIZE" = "$P28_NEW_SIZE" ]; then
    echo "== 已经是新 GPT 分区布局，跳过重分区 =="
  else
    echo "错误: p27 已是新布局但 p28 不正确($P28_START/$P28_SIZE)，拒绝继续"; exit 1
  fi
elif [ "$P27_START" = "$P27_OLD_START" ]; then
  NEED_GPT=1
else
  echo "错误: 当前 p27 起始扇区($P27_START)既不是原布局也不是目标布局，拒绝写入"; exit 1
fi

if [ "$NEED_GPT" = "1" ]; then
  echo "== 写入新 GPT（只改 p27 + 新增 p28，p1~p26 不动）=="
  # 先备份当前主 GPT 到内存盘，便于排错
  dd if="$DISK" of=/tmp/old-gpt-primary.bin bs=512 count=34 2>/dev/null || true
  dd if="$GPT_PRIMARY" of="$DISK" bs=512 count=34 conv=fsync
  dd if="$GPT_BACKUP" of="$DISK" bs=512 seek=$((EXPECT_DISK_SECTORS - 33)) conv=fsync
  sync
  blockdev --rereadpt "$DISK" 2>/dev/null || true
  sleep 2
  # 等待内核识别新分区
  i=0
  while [ "$i" -lt 8 ]; do
    P27_START=$(dev_start mmcblk0p27); P27_SIZE=$(dev_size mmcblk0p27)
    P28_START=$(dev_start mmcblk0p28); P28_SIZE=$(dev_size mmcblk0p28)
    if [ "$P27_START" = "$P27_NEW_START" ] && [ "$P27_SIZE" = "$P27_NEW_SIZE" ] \
       && [ "$P28_START" = "$P28_NEW_START" ] && [ "$P28_SIZE" = "$P28_NEW_SIZE" ]; then
      break
    fi
    sleep 1; i=$((i+1))
  done
  echo "重读后 p27: start=$P27_START size=$P27_SIZE ; p28: start=$P28_START size=$P28_SIZE"
  if [ "$P27_START" != "$P27_NEW_START" ] || [ "$P27_SIZE" != "$P27_NEW_SIZE" ] \
     || [ "$P28_START" != "$P28_NEW_START" ] || [ "$P28_SIZE" != "$P28_NEW_SIZE" ]; then
    echo "错误: 内核未识别到新分区表。GPT 已写入，但尚未写任何数据；请重启回 initramfs 后再执行本脚本（会跳过重分区直接刷写）"
    exit 1
  fi
fi

# ---------- 写内核 ----------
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

# ---------- 清理旧文件系统标识 ----------
echo "== 清除 p27/p28 旧文件系统头（旧 p27 数据仍留在新 p28 起始处，必须清除）=="
dd if=/dev/zero of=/dev/mmcblk0p28 bs=1M count=32 conv=fsync
dd if=/dev/zero of=/dev/mmcblk0p27 bs=1M count=16 conv=fsync

# ---------- 写 rootfs ----------
echo "== 写 rootfs 到 p27（6GiB）=="
case "$ROOTFS" in
  http://*|https://*)
    command -v curl >/dev/null 2>&1 || { echo "缺少 curl"; exit 1; }
    FIFO=/tmp/rootfs-stream.fifo
    rm -f "$FIFO"; mkfifo "$FIFO"
    ( curl -fsSL "$ROOTFS" | tee "$FIFO" | sha256sum | awk '{print $1}' > /tmp/rootfs.actual.sha256 ) &
    CPID=$!
    case "$ROOTFS" in
      *.xz|*.xz\?*) xz -dc < "$FIFO" | dd of=/dev/mmcblk0p27 bs=4M conv=fsync ;;
      *) dd if="$FIFO" of=/dev/mmcblk0p27 bs=4M conv=fsync ;;
    esac
    wait "$CPID" || echo "警告: curl 下载进程返回非 0"
    rm -f "$FIFO"
    ACTUAL=$(cat /tmp/rootfs.actual.sha256 2>/dev/null || echo missing)
    echo "rootfs.xz 实际 SHA256: $ACTUAL"
    if [ -n "${EXPECT_ROOTFS_SHA256:-}" ]; then
      echo "rootfs.xz 期望 SHA256: $EXPECT_ROOTFS_SHA256"
      [ "$ACTUAL" = "$EXPECT_ROOTFS_SHA256" ] || { echo "错误: rootfs SHA256 不匹配，请重新刷写 rootfs"; exit 1; }
      echo "ROOTFS SHA256 OK"
    fi ;;
  *)
    [ -f "$ROOTFS" ] || { echo "找不到 rootfs: $ROOTFS"; exit 1; }
    case "$ROOTFS" in
      *.xz)
        command -v xz >/dev/null 2>&1 || { echo "缺少 xz，请先 apk add xz"; exit 1; }
        xz -dc "$ROOTFS" | dd of=/dev/mmcblk0p27 bs=4M conv=fsync ;;
      *) dd if="$ROOTFS" of=/dev/mmcblk0p27 bs=4M conv=fsync ;;
    esac ;;
esac

sync
echo "写入完成。未自动重启，请手动执行 reboot。"
echo "首次启动会自动把 p27 扩展到 6GiB，并把 p28（约221.48GiB）格式化为 ext4 挂载到 /software。"
