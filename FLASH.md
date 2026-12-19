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

## 第三步：下载并刷写最新 Release（不自动重启）

```sh
TAG=$(curl -fsSL https://api.github.com/repos/leileia-bot/inextos-ax1800pro/releases/latest \
  | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
BASE="https://github.com/leileia-bot/inextos-ax1800pro/releases/download/$TAG"
echo "使用 Release: $TAG"

curl -fsSL "$BASE/sha256sums.txt" -o /tmp/sha256sums.txt
cat /tmp/sha256sums.txt

# 1) 下载内核、校验并写入主内核槽 p16
curl -fsSL "$BASE/inextos-kernel.itb" -o /tmp/inextos-kernel.itb
EXPECT_K=$(awk '$2=="inextos-kernel.itb"{print $1}' /tmp/sha256sums.txt)
echo "$EXPECT_K  /tmp/inextos-kernel.itb" | sha256sum -c -
dd if=/tmp/inextos-kernel.itb of=/dev/mmcblk0p16 bs=4M conv=fsync

# 2) 流式下载 rootfs：边校验压缩包、边解压、边写入 p27（避免占用内存）
EXPECT_R=$(awk '$2=="inextos-rootfs-ax1800pro.ext4.xz"{print $1}' /tmp/sha256sums.txt)
curl -fsSL "$BASE/inextos-rootfs-ax1800pro.ext4.xz" \
  | tee >(sha256sum > /tmp/rootfs.sha256) \
  | xz -dc \
  | dd of=/dev/mmcblk0p27 bs=4M conv=fsync

sync

# 3) 确认压缩包哈希与 sha256sums.txt 一致
echo "rootfs.xz 实际 SHA256: $(awk '{print $1}' /tmp/rootfs.sha256)"
echo "rootfs.xz 期望 SHA256: $EXPECT_R"
test "$(awk '{print $1}' /tmp/rootfs.sha256)" = "$EXPECT_R" && echo "ROOTFS SHA256 OK"
```

确认内核校验输出 `OK`、rootfs 输出 `ROOTFS SHA256 OK` 后，再手动重启：

```sh
reboot
```
