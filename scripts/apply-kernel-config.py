#!/usr/bin/env python3
"""把 iNextOS 启动所需的 Debian/systemd 内核选项写入 OpenWrt 6.12 配置。"""
import pathlib
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
CONFIGS = [
    ROOT / "target/linux/generic/config-6.12",
    ROOT / "target/linux/qualcommax/config-6.12",
]

OPTS = {
    # 启动与根文件系统
    "CONFIG_EXT4_FS": "y",
    "CONFIG_EXT4_FS_POSIX_ACL": "y",
    "CONFIG_EXT4_FS_SECURITY": "y",
    # 压缩 FIT 使用 U-Boot 普遍支持的 gzip；用 -Os 压进 12MiB 内核槽
    "CONFIG_CC_OPTIMIZE_FOR_SIZE": "y",
    "CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE": "n",
    "CONFIG_DEBUG_KERNEL": "n",
    "CONFIG_DEBUG_INFO": "y",
    "CONFIG_BPF_JIT": "y",
    "CONFIG_FANOTIFY_ACCESS_PERMISSIONS": "n",
    # 亚瑟是纯 eMMC 设备，不启用 MTD/SPI-NAND/UBI，显著减小内核
    "CONFIG_MTD": "n",
    "CONFIG_MTD_BLOCK": "n",
    "CONFIG_MTD_UBI": "n",
    "CONFIG_MTD_SPI_NOR": "n",
    "CONFIG_MTD_NAND_CORE": "n",
    "CONFIG_MTD_RAW_NAND": "n",
    "CONFIG_MTD_NAND_QCOM": "n",
    "CONFIG_MTD_CFI": "n",
    "CONFIG_MTD_PHYSMAP_OF": "n",
    "CONFIG_MTD_QCOMSMEM_PARTS": "n",
    "CONFIG_MTD_OF_PARTS": "n",
    "CONFIG_MTD_SPLIT": "n",
    "CONFIG_MTD_SPLIT_SUPPORT": "n",
    "CONFIG_USB_SERIAL_GENERIC": "n",
    "CONFIG_USB_NET_DRIVERS": "n",
    "CONFIG_USB_VIDEO_CLASS_INPUT_EVDEV": "n",
    "CONFIG_ARM64_SVE": "n",
    "CONFIG_EFI_PARTITION": "y",
    "CONFIG_MSDOS_PARTITION": "y",
    "CONFIG_BLK_DEV_INITRD": "y",
    "CONFIG_CMDLINE": '"root=/dev/mmcblk0p27 rootfstype=ext4 rootwait rw console=ttyMSM0,115200n8"',
    "CONFIG_CMDLINE_FORCE": "y",
    # systemd 基础
    "CONFIG_CGROUPS": "y",
    "CONFIG_CGROUP_SCHED": "y",
    "CONFIG_FAIR_GROUP_SCHED": "y",
    "CONFIG_CFS_BANDWIDTH": "y",
    "CONFIG_CGROUP_PIDS": "y",
    "CONFIG_CGROUP_FREEZER": "y",
    "CONFIG_CGROUP_CPUACCT": "y",
    "CONFIG_CGROUP_DEVICE": "y",
    "CONFIG_CGROUP_BPF": "y",
    "CONFIG_CPUSETS": "y",
    "CONFIG_MEMCG": "y",
    "CONFIG_NAMESPACES": "y",
    "CONFIG_UTS_NS": "y",
    "CONFIG_IPC_NS": "y",
    "CONFIG_USER_NS": "y",
    "CONFIG_PID_NS": "y",
    "CONFIG_NET_NS": "y",
    "CONFIG_TIME_NS": "y",
    "CONFIG_SECCOMP": "y",
    "CONFIG_SECCOMP_FILTER": "y",
    "CONFIG_AUTOFS_FS": "y",
    "CONFIG_FANOTIFY": "y",
    "CONFIG_FANOTIFY_ACCESS_PERMISSIONS": "n",
    "CONFIG_INOTIFY_USER": "y",
    "CONFIG_FHANDLE": "y",
    "CONFIG_DEVTMPFS": "y",
    "CONFIG_DEVTMPFS_MOUNT": "y",
    "CONFIG_TMPFS": "y",
    "CONFIG_TMPFS_POSIX_ACL": "y",
    "CONFIG_TMPFS_XATTR": "y",
    "CONFIG_POSIX_MQUEUE": "y",
    "CONFIG_AIO": "y",
    "CONFIG_EPOLL": "y",
    "CONFIG_SIGNALFD": "y",
    "CONFIG_TIMERFD": "y",
    "CONFIG_EVENTFD": "y",
    "CONFIG_MEMFD_CREATE": "y",
    "CONFIG_KCMP": "y",
    "CONFIG_KEYS": "y",
    # eBPF / dae / BTF / iNextOS 网络能力
    "CONFIG_BPF": "y",
    "CONFIG_BPF_SYSCALL": "y",
    "CONFIG_BPF_JIT": "y",
    "CONFIG_BPF_JIT_DEFAULT_ON": "y",
    "CONFIG_BPF_STREAM_PARSER": "y",
    "CONFIG_DEBUG_INFO_BTF": "y",
    "CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT": "y",
    "CONFIG_DEBUG_INFO_REDUCED": "n",
    "CONFIG_KPROBES": "y",
    "CONFIG_KPROBE_EVENTS": "y",
    "CONFIG_BPF_EVENTS": "y",
    "CONFIG_PERF_EVENTS": "y",
    "CONFIG_FTRACE": "y",
    "CONFIG_NET_INGRESS": "y",
    "CONFIG_NET_EGRESS": "y",
    "CONFIG_NET_CLS_ACT": "y",
    "CONFIG_NET_SCH_INGRESS": "y",
    "CONFIG_NET_CLS_BPF": "y",
    "CONFIG_UNIX_DIAG": "y",
    "CONFIG_INET_DIAG": "y",
    "CONFIG_NETLINK_DIAG": "y",
    "CONFIG_PACKET_DIAG": "y",
    # 下面这些符号在打开 CGROUPS/NAMESPACES/DIAG 后会变成可配置项，
    # 必须显式给出取值，否则内核 syncconfig 在非交互构建里直接失败。
    "CONFIG_MEMCG_V1": "n",
    "CONFIG_BLK_CGROUP": "n",
    "CONFIG_RT_GROUP_SCHED": "n",
    "CONFIG_CGROUP_RDMA": "n",
    "CONFIG_CPUSETS_V1": "n",
    "CONFIG_PROC_PID_CPUSET": "n",
    "CONFIG_CGROUP_DEBUG": "n",
    "CONFIG_INITRAMFS_FORCE": "n",
    "CONFIG_INET_RAW_DIAG": "n",
    "CONFIG_INET_DIAG_DESTROY": "n",
    "CONFIG_NET_CLS_CGROUP": "n",
    "CONFIG_CGROUP_NET_PRIO": "n",
    "CONFIG_CGROUP_NET_CLASSID": "n",
    "CONFIG_FRAME_WARN": "2048",
}


def main() -> int:
    for cfg in CONFIGS:
        if not cfg.exists():
            print(f"缺少配置: {cfg}", file=sys.stderr)
            return 1
        lines = cfg.read_text().splitlines()
        keys = set(OPTS)
        out = []
        for line in lines:
            key = line.split("=", 1)[0].strip()
            if key.startswith("# CONFIG_"):
                key = key[2:].split()[0]
            if key in keys:
                continue
            out.append(line)
        out.append("")
        out.append("# ==== iNextOS AX1800 Pro Debian/systemd requirements ====")
        for k, v in OPTS.items():
            out.append(f"# {k} is not set" if v == "n" else f"{k}={v}")
        cfg.write_text("\n".join(out) + "\n")
        print(f"updated {cfg} (+{len(OPTS)})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())