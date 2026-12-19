# inextos-ax1800pro

iNextOS ARM64（Debian 13 trixie）移植到京东云亚瑟 AX1800 Pro（qualcommax / ipq60xx / `jdcloud_re-ss-01`）的云编译仓库。

每月 1 日北京时间 08:00 自动构建一次，每次都会重新解析最新源码，不在工作流里锁死旧版本：

- OpenWrt `openwrt-25.12` 分支最新提交及该提交对应的 6.12 内核版本；
- iNextOS 官网下载接口中最新的 K50S ARM64 最小固件；
- GitHub `skylink9119/DaeStudio` 最新 Release 的 ARM64 离线包（并校验 Release digest）。

## 产物

每次成功构建会发布一个 Release，包含：

- `inextos-kernel.itb`：当次 OpenWrt 25.12 最新 6.12 内核 + `ipq6000-re-ss-01.dtb` 的 FIT 内核（强制 cmdline `root=/dev/mmcblk0p28 rootfstype=ext4`）
- `inextos-rootfs-ax1800pro.ext4.xz`：完整 iNextOS ARM64 rootfs（ext4 初始大小按实际内容自适应，最小 4096MiB，首次启动自动扩展到整个 p28；内置最新 DaeStudio）
- `gpt.bin`：U-Boot Web 刷的大分区 GPT（p27=3GiB download，p28=约224.48GiB rootfs）
- `gpt-backup.bin`：盘尾备份 GPT
- `install-to-emmc.sh`：在普通 OpenWrt 维护系统中执行的写入脚本（可选）
- `build-versions.txt`：本次构建使用的 OpenWrt 提交/内核/iNextOS/DaeStudio 版本
- `sha256sums.txt`

## 适配方式

- 内核：每次构建拉取 OpenWrt 官方 `openwrt-25.12` 分支最新提交并自动读取对应 6.12 内核版本，叠加本仓库的亚瑟板级回移补丁，并补上 systemd / Debian 所需内核选项（cgroups、namespaces、seccomp、ext4 内建等）。若上游改动导致板级补丁冲突，构建会直接失败提醒人工处理，不会悄悄产出旧版/坏版固件。
- 用户态：直接使用 iNextOS 官方 ARM64 镜像（K50S 版本作为通用 ARM64 rootfs 来源），替换掉 Rockchip 内核模块/固件，换成亚瑟的模块和 ath11k 固件。
- 用户态：完整保留 iNextOS 原始 rootfs（不裁剪组件），仅替换为 IPQ6000 内核模块/固件与 ath11k 固件；安装到 p28 后由 `inextos-ax1800-growroot` 在线扩展到约 224.48GiB。
- DaeStudio：内置 `daed-next` 面板（`:2023`）、`dae` 内核与 GeoIP/GeoSite；内核开启 BTF/eBPF/KPROBES，面板地址 `http://192.168.1.1:2023`。
- 网络：启动时自动识别有线网口并组成 `br-lan1`，固定管理地址 `192.168.1.1/24`；ART（p15）WiFi 校准数据会在模块加载前自动提取到 `/lib/firmware/ath11k/IPQ6018/hw1.0/`。

## 刷入（p27=3GiB 下载暂存，p28=约224.48GiB rootfs）

> 先 U-Boot Web 刷 `repartition/gpt.bin` 大分区，再用普通 OpenWrt 维护系统把文件下载到 p27 并刷 p16 内核 + p28 rootfs（不用 initramfs），完整命令见 [FLASH.md](FLASH.md)。

1. 备份 eMMC（尤其 p15 ART）。
2. U-Boot Web 刷 `repartition/gpt.bin`，再刷普通 OpenWrt factory 固件进入维护系统。
3. 在普通 OpenWrt SSH 中按 [FLASH.md](FLASH.md) 安装插件、格式化并挂载 p27（3GiB 下载暂存），把 Release 下载到 `/mnt/p27`。
4. 刷写：`gpt-backup.bin` 写盘尾 → `inextos-kernel.itb` 写 p16 → `inextos-rootfs-ax1800pro.ext4.xz` 解压写 p28，然后 `reboot`（脚本不自动重启）。

## 首次启动

- 电脑接 LAN 口，手动设置 IP `192.168.1.2/24`，浏览器打开 `http://192.168.1.1`。
- SSH/串口 root 密码：`root`（构建时重设）。
- Web 端按 iNextOS 首次初始化流程操作。

## 风险 / 限制

- 亚瑟 RAM 为 512MB/1GB，iNextOS 官方建议 4GB，实际运行（Docker/桌面/媒体服务）可能严重吃紧，这是**试验性移植**。
- 不包含 KVM（IPQ6000 无可用虚拟化硬件支持）。
- 回退：U-Boot Web 重刷普通 OpenWrt factory 固件即可恢复维护系统。