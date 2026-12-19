# AX1800 Pro initramfs 刷机命令

本仓库内置 OpenWrt initramfs：

- `initramfs/openwrt-25.12-ipq60xx-jdcloud_re-ss-01-initramfs.itb`
- 目标机型：京东云亚瑟 AX1800 Pro（`jdcloud,re-ss-01` / IPQ6018 / IPQ6000）
- SHA256：`7b8856a70fce490532c9e0c80626385106fa4d24d995cf964ff17acb045d72fc`

## 第一步：U-Boot 启动 initramfs

1. 电脑接路由器 LAN 口，设置静态 IP `192.168.1.2/24`。
2. 路由器断电，按住 Reset 再上电，进入 U-Boot Web 恢复页面。
3. 上传 `initramfs/openwrt-25.12-ipq60xx-jdcloud_re-ss-01-initramfs.itb` 并启动。
4. 浏览器打开 `http://192.168.1.1` 或 SSH 登录 `root@192.168.1.1`（无密码）。

## 第二步：安装刷机所需插件（先在 initramfs 里执行）

```sh
echo "https://downloads.openwrt.org/releases/25.12-SNAPSHOT/packages/aarch64_cortex-a53/packages/packages.adb" >> /etc/apk/repositories.d/distfeeds.list
apk update
apk add curl xz-utils xz

command -v curl
command -v xz
```

> `curl` 用于下载固件，`xz` 是实际提供 `/usr/bin/xz` 的包（`xz-utils` 只是元包）。
> 初始化内存约 455MiB，不要把 700MB+ 的 rootfs 下载到 `/tmp`，下面用管道边解压边写入 p27。

## 第三步：下载大分区文件并通过 `install-to-emmc.sh` 自动重分区 + 刷写（不自动重启）

> 新布局：保留 p1~p26，p27 缩到盘尾 6GiB（rootfs + 约 3GB 下载固件空间），原 p27 空出的空间新建 p28 约 221.48GiB 软件分区，首次启动自动格式化 ext4 并挂载 `/software`。脚本会先核对 eMMC 总扇区必须为 `483328000` 并校验 GPT 文件 SHA256，不符合会直接拒绝写入。

```sh
TAG=$(curl -fsSL https://api.github.com/repos/leileia-bot/inextos-ax1800pro/releases/latest \
  | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
BASE="https://github.com/leileia-bot/inextos-ax1800pro/releases/download/$TAG"
echo "使用 Release: $TAG"

mkdir -p /tmp/inextos-reflash && cd /tmp/inextos-reflash
curl -fsSL "$BASE/sha256sums.txt" -o sha256sums.txt
cat sha256sums.txt
for f in inextos-kernel.itb install-to-emmc.sh gpt-primary.bin gpt-backup.bin; do
  curl -fsSL "$BASE/$f" -o "$f"
done

# 校验内核与 GPT 文件
awk '$2=="inextos-kernel.itb" || $2=="gpt-primary.bin" || $2=="gpt-backup.bin"' sha256sums.txt > check.sha
sha256sum -c check.sha

# 自动写入新 GPT → 校验 p27/p28 → 写内核 → 流式下载 rootfs 并写 p27（不占内存）
EXPECT_R=$(awk '$2=="inextos-rootfs-ax1800pro.ext4.xz"{print $1}' sha256sums.txt)
EXPECT_ROOTFS_SHA256="$EXPECT_R" sh install-to-emmc.sh \
  /tmp/inextos-reflash/inextos-kernel.itb \
  "$BASE/inextos-rootfs-ax1800pro.ext4.xz" \
  /tmp/inextos-reflash/gpt-primary.bin \
  /tmp/inextos-reflash/gpt-backup.bin
```

若脚本提示“内核未识别到新分区表”，GPT 已安全写入且还没写任何数据：直接重启回 initramfs，再执行上面同一条 `EXPECT_ROOTFS_SHA256=... sh install-to-emmc.sh ...` 命令即可（会自动跳过重分区）。

确认输出 `ROOTFS SHA256 OK` 后，手动重启：

```sh
reboot
```
