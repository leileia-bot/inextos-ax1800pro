# AX1800 Pro 大分区 + 普通 OpenWrt 维护系统刷机命令

目标布局（GPT 文件在 `repartition/`）：

- `p1~p26`：保持原样（p15 ART、p16 内核槽、p18 普通 OpenWrt 系统分区 2GiB 都不动）
- `p27`：`6273024..12564479`，**3GiB 下载暂存分区**（格式化为 ext4，标签 `download`，iNextOS 启动后挂载 `/downloads`）
- `p28`：`12566528..483327966`，**约 224.48GiB rootfs 系统分区**（iNextOS 安装在这里，内核 cmdline `root=/dev/mmcblk0p28`）
- 文件：
  - `repartition/gpt.bin`（17,408B，U-Boot Web 刷的主 GPT，SHA256 `6551afa271a2a321fb483903aa08e00342af65e18c3d9a4d0785b720c5c06d91`）
  - `repartition/gpt-backup.bin`（16,896B，盘尾备份 GPT，SHA256 `f247f4ff5717dc09f58caf845d82a10adbc1564adb9a9d72bf5bfbd85536d9fc`）

全程不使用 OpenWrt initramfs。

## 第一步：U-Boot Web 刷 GPT 和普通 OpenWrt 工厂固件

1. 电脑接 LAN 口，静态 IP `192.168.1.2/24`，断电按住 Reset 上电进入 U-Boot Web。
2. 在 U-Boot Web 的“刷 GPT / 分区表”页面上传 **`repartition/gpt.bin`**（只传这个 17KB 文件，不要传 `gpt-backup.bin`）。
3. 在 U-Boot Web 的“刷固件”页面上传你现有的普通 OpenWrt **factory 固件**，启动进入普通 OpenWrt。
4. 按该 OpenWrt 的默认地址 SSH 登录（通常是 `root@192.168.1.1`）。

## 第二步：在普通 OpenWrt 里安装插件（先执行）

OpenWrt 25.12（apk）：

```sh
apk update
apk add curl xz-utils xz e2fsprogs kmod-fs-ext4
command -v curl mkfs.ext4 xz
```

如果该维护系统还是 opkg：

```sh
opkg update
opkg install curl xz e2fsprogs kmod-fs-ext4
command -v curl mkfs.ext4 xz
```

## 第三步：确认 GPT 已经生效

```sh
cat /sys/class/block/mmcblk0/size
cat /sys/class/block/mmcblk0p27/start
cat /sys/class/block/mmcblk0p27/size
cat /sys/class/block/mmcblk0p28/start
cat /sys/class/block/mmcblk0p28/size
```

必须依次是：

```text
483328000
6273024
6291456
12566528
470761439
```

## 第四步：准备 p27 下载分区，下载最新 Release 到 p27

```sh
# 格式化并挂载 p27（3GiB 下载暂存区）
umount /mnt/p27 2>/dev/null || true
mkfs.ext4 -F -L download /dev/mmcblk0p27
mkdir -p /mnt/p27
mount /dev/mmcblk0p27 /mnt/p27
df -h /mnt/p27

# 获取最新 Release
TAG=$(curl -fsSL https://api.github.com/repos/leileia-bot/inextos-ax1800pro/releases/latest \
  | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
BASE="https://github.com/leileia-bot/inextos-ax1800pro/releases/download/$TAG"
echo "使用 Release: $TAG"

cd /mnt/p27
curl -fsSL "$BASE/sha256sums.txt" -o sha256sums.txt
for f in gpt-backup.bin inextos-kernel.itb inextos-rootfs-ax1800pro.ext4.xz install-to-emmc.sh; do
  curl -fL "$BASE/$f" -o "$f"
done

awk '$2=="gpt-backup.bin" || $2=="inextos-kernel.itb" || $2=="inextos-rootfs-ax1800pro.ext4.xz" || $2=="install-to-emmc.sh"' sha256sums.txt > check.sha
sha256sum -c check.sha
ls -lh /mnt/p27
```

确认四个文件全部 `OK`。

## 第五步：直接刷写（备份 GPT 盘尾 → 内核 p16 → rootfs p28，不自动重启）

```sh
cd /mnt/p27

# 1) 把备份 GPT 写到 eMMC 盘尾（主 GPT 已由 U-Boot 写入）
dd if=gpt-backup.bin of=/dev/mmcblk0 bs=512 seek=$(( $(cat /sys/class/block/mmcblk0/size) - 33 )) conv=fsync

# 2) 内核写入主内核槽 p16
dd if=inextos-kernel.itb of=/dev/mmcblk0p16 bs=4M conv=fsync

# 3) rootfs 解压写入 p28（约224.48GiB 系统分区；不能写 p27）
xz -dc inextos-rootfs-ax1800pro.ext4.xz | dd of=/dev/mmcblk0p28 bs=4M conv=fsync

sync
echo "刷写完成，请手动执行 reboot"
```

也可以直接用脚本完成第 1~3 步（会校验 p27/p28 位置和 rootfs SHA256）：

```sh
EXPECT_ROOTFS_SHA256=$(awk '$2=="inextos-rootfs-ax1800pro.ext4.xz"{print $1}' /mnt/p27/sha256sums.txt) \
  sh /mnt/p27/install-to-emmc.sh /mnt/p27/inextos-kernel.itb /mnt/p27/inextos-rootfs-ax1800pro.ext4.xz
```

## 第六步：重启

```sh
reboot
```

首次启动后：iNextOS 根文件系统自动扩展到整个 p28（约224.48GiB），p27 自动挂载到 `/downloads`（保留里面下载的 Release 文件）。
