# inextos-ax1800pro

iNextOS ARM64（iNextOSA 26.2.1 / Debian 13 trixie）移植到京东云亚瑟 AX1800 Pro（qualcommax / ipq60xx / `jdcloud_re-ss-01`）的云编译仓库。

## 产物

每次成功构建会发布一个 Release，包含：

- `inextos-kernel.itb`：Linux 6.12.120 + `ipq6000-re-ss-01.dtb` 的 FIT 内核（强制 cmdline `root=/dev/mmcblk0p27 rootfstype=ext4`）
- `inextos-rootfs-ax1800pro.ext4.xz`：裁剪后的 iNextOS ARM64 rootfs（ext4 初始 4096MiB，首次启动自动扩展到整个 p27；内置 DaeStudio）
- `install-to-emmc.sh`：在已有 OpenWrt 上执行的写入脚本
- `sha256sums.txt`

## 适配方式

- 内核：OpenWrt 官方 `openwrt-25.12` + 6.12.120，叠加本仓库的亚瑟板级回移补丁，并补上 systemd / Debian 所需内核选项（cgroups、namespaces、seccomp、ext4 内建等）。
- 用户态：直接使用 iNextOS 官方 ARM64 镜像（K50S 版本作为通用 ARM64 rootfs 来源），替换掉 Rockchip 内核模块/固件，换成亚瑟的模块和 ath11k 固件。
- 裁剪：删除 Rockchip 的 `modules`、`firmware`、`linux-image`、Chromium、文档/多语言包、apt/dpkg 缓存等；初始 rootfs 约 1984MiB，安装到 p27 后由 `inextos-ax1800-growroot` 在线扩展到整个 p27。
- DaeStudio：内置 `daed-next` 面板（`:2023`）、`dae` 内核与 GeoIP/GeoSite；内核开启 BTF/eBPF/KPROBES，面板地址 `http://192.168.1.1:2023`。
- 网络：启动时自动识别有线网口并组成 `br-lan1`，固定管理地址 `192.168.1.1/24`；ART（p15）WiFi 校准数据会在模块加载前自动提取到 `/lib/firmware/ath11k/IPQ6018/hw1.0/`。

## 刷入（rootfs 写入 p27，会清空 p27 原有数据）

> 使用仓库内置 initramfs 从 U-Boot 启动并刷写的完整命令见 [FLASH.md](FLASH.md)。

1. 备份 eMMC（尤其 p15 ART）。
2. 确认存在 p27 大分区（`/dev/mmcblk0p27`，≥ 1800MiB）。**写入前请备份 p27 上需要保留的数据，安装脚本会清空 p27。**
3. 把 Release 里的 `inextos-kernel.itb`、`inextos-rootfs-ax1800pro.ext4.xz`、`install-to-emmc.sh` 传到亚瑟（建议放 U 盘或数据分区，不要放 512M/1G 内存的 `/tmp`）。
4. root 执行：

```sh
sh install-to-emmc.sh /path/to/inextos-kernel.itb /path/to/inextos-rootfs-ax1800pro.ext4.xz
```

脚本会把内核写到主内核槽 p16，rootfs 写到 p27 后自动重启（p17 若不足 12MiB 会自动跳过）。

## 首次启动

- 电脑接 LAN 口，手动设置 IP `192.168.1.2/24`，浏览器打开 `http://192.168.1.1`。
- SSH/串口 root 密码：`root`（构建时重设）。
- Web 端按 iNextOS 首次初始化流程操作。

## 风险 / 限制

- 亚瑟 RAM 为 512MB/1GB，iNextOS 官方建议 4GB，实际运行（Docker/桌面/媒体服务）可能严重吃紧，这是**试验性移植**。
- 不包含 KVM（IPQ6000 无可用虚拟化硬件支持）；Chromium 已裁剪。
- 回退：U-Boot 进入 OpenWrt initramfs / 重新刷 OpenWrt sysupgrade。