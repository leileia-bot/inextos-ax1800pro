#!/bin/bash
# iNextOS AX1800 Pro in-place repair:
# 1) 修复 /etc 与 systemd 单元属主
# 2) 补充 /run/sshd drop-in，确保 ssh.service 能启动
# 3) 恢复被早期精简 rootfs 删除的 dpkg/apt 数据库
#
# 可在 iNextOS Web「系统设置 -> 计划任务 -> 自定义命令」中以 root 执行：
#   curl -fsSL <本脚本地址> | bash

set -u

LOG=/root/inextos-repair.log
exec > >(tee -a "$LOG") 2>&1

DPKG_FIX_URL="${DPKG_FIX_URL:-https://aka.doubaocdn.com/s/HaLGuFm1CT}"
DPKG_FIX_SHA256="c7e13e4be6acc996bb2610ce94d6ec00b653c3938a2e91a9bb1f7f4144f4ec96"
DPKG_FIX=/tmp/inextos-dpkg-apt-fix.tar.gz

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export DEBIAN_FRONTEND=noninteractive

echo
echo "============================================================"
echo "iNextOS AX1800 Pro repair start: $(date '+%F %T %z')"
echo "============================================================"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: 必须以 root 身份运行"
  exit 1
fi

SSH_OK=0
DPKG_OK=0

log_tail() {
  echo "----- $1 (last 40 lines) -----"
  tail -n 40 "$2" 2>/dev/null || true
  echo "----- end $1 -----"
}

# ------------------------------------------------------------------
# 1. SSH 修复
# ------------------------------------------------------------------
echo
echo "[1/4] 修复目录属主与 SSH 配置"

# overlay 在旧版云编译里带入了 GitHub runner 的 1001:1001 属主
chown root:root /etc /etc/systemd /etc/systemd/system 2>/dev/null || true
chown -R root:root /etc/ssh /etc/systemd/system /etc/modules-load.d 2>/dev/null || true
chown root:root /usr/local/sbin /usr/local/bin 2>/dev/null || true
chmod 755 /etc /etc/systemd /etc/systemd/system /etc/ssh 2>/dev/null || true
chmod 755 /usr/local/sbin /usr/local/bin 2>/dev/null || true

mkdir -p /run/sshd
chmod 755 /run/sshd

mkdir -p /etc/systemd/system/ssh.service.d
cat > /etc/systemd/system/ssh.service.d/10-inextos-runsshd.conf <<'EOF'
[Service]
ExecStartPre=
ExecStartPre=/bin/mkdir -p -m 0755 /run/sshd
ExecStartPre=/usr/sbin/sshd -t
EOF
chmod 644 /etc/systemd/system/ssh.service.d/10-inextos-runsshd.conf

# 确认 sshd_config 加载 sshd_config.d
if ! grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config; then
  echo 'Include /etc/ssh/sshd_config.d/*.conf' >> /etc/ssh/sshd_config
fi
mkdir -p /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/99-inextos-port.conf <<'EOF'
PermitRootLogin yes
PasswordAuthentication yes
PubkeyAuthentication yes
UsePAM yes
EOF
chmod 755 /etc/ssh /etc/ssh/sshd_config.d
chmod 644 /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf
rm -f /etc/ssh/sshd_not_to_be_run

# 补齐 host key
for t in rsa ecdsa ed25519; do
  if [ ! -s "/etc/ssh/ssh_host_${t}_key" ]; then
    echo "生成缺失的 host key: ${t}"
    ssh-keygen -q -t "$t" -N '' -C "root@inextos-ax1800pro" -f "/etc/ssh/ssh_host_${t}_key" || true
  fi
  chmod 600 "/etc/ssh/ssh_host_${t}_key" 2>/dev/null || true
  chmod 644 "/etc/ssh/ssh_host_${t}_key.pub" 2>/dev/null || true
done
chown -R root:root /etc/ssh

# 写入开机自检脚本与 service，后续不再受属主/host key 问题影响
cat > /usr/local/sbin/inextos-ax1800-ssh-keygen <<'EOF'
#!/bin/bash
set -u
mkdir -p /run/sshd
chmod 755 /run/sshd
chown -R root:root /etc/ssh
chmod 755 /etc/ssh
[ -d /etc/ssh/sshd_config.d ] && chmod 755 /etc/ssh/sshd_config.d
chmod 644 /etc/ssh/sshd_config 2>/dev/null || true
chmod 644 /etc/ssh/sshd_config.d/*.conf 2>/dev/null || true
if ! compgen -G '/etc/ssh/ssh_host_*_key' >/dev/null; then
  /usr/bin/ssh-keygen -A
fi
chmod 600 /etc/ssh/ssh_host_*_key 2>/dev/null || true
chmod 644 /etc/ssh/ssh_host_*_key.pub 2>/dev/null || true
EOF
chmod 755 /usr/local/sbin/inextos-ax1800-ssh-keygen

cat > /etc/systemd/system/inextos-ax1800-ssh-keygen.service <<'EOF'
[Unit]
Description=Ensure iNextOS SSH host keys and ownership
Before=ssh.service sshd.service
After=local-fs.target
ConditionPathExists=!/etc/ssh/sshd_not_to_be_run

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/inextos-ax1800-ssh-keygen

[Install]
WantedBy=multi-user.target ssh.service
EOF
chmod 644 /etc/systemd/system/inextos-ax1800-ssh-keygen.service

mkdir -p /etc/systemd/system/multi-user.target.wants /etc/systemd/system/ssh.service.wants
ln -sfn /etc/systemd/system/inextos-ax1800-ssh-keygen.service /etc/systemd/system/multi-user.target.wants/inextos-ax1800-ssh-keygen.service
ln -sfn /etc/systemd/system/inextos-ax1800-ssh-keygen.service /etc/systemd/system/ssh.service.wants/inextos-ax1800-ssh-keygen.service
ln -sfn /usr/lib/systemd/system/ssh.service /etc/systemd/system/multi-user.target.wants/ssh.service

chown -R root:root /etc/systemd/system
chmod 644 /etc/systemd/system/inextos-ax1800-ssh-keygen.service

echo "[2/4] 校验 sshd 配置并启动 ssh.service"
if /usr/sbin/sshd -t >/tmp/inextos-sshd-test.log 2>&1; then
  echo "sshd -t: OK"
else
  echo "sshd -t: FAILED"
  cat /tmp/inextos-sshd-test.log
fi

systemctl daemon-reload || true
systemctl unmask ssh.service 2>/dev/null || true
systemctl enable ssh.service 2>/dev/null || true
systemctl reset-failed ssh.service 2>/dev/null || true
systemctl restart ssh.service
sleep 1

if systemctl is-active --quiet ssh.service; then
  echo "[OK] ssh.service 已运行"
  ssh -V 2>&1 | head -1 || true
  SSH_OK=1
else
  echo "[FAIL] ssh.service 仍未运行"
  systemctl status ssh.service --no-pager -l 2>&1 | tail -n 30 || true
  journalctl -u ssh.service -n 60 --no-pager 2>&1 | tail -n 60 || true
fi

# ------------------------------------------------------------------
# 2. 恢复 dpkg/apt 数据库
# ------------------------------------------------------------------
echo
echo "[3/4] 检查并恢复 dpkg/apt 数据库"

if [ -s /var/lib/dpkg/status ] && [ -s /var/lib/dpkg/status-old ] && command -v apt-get >/dev/null 2>&1; then
  echo "dpkg 数据库已存在: $(wc -l < /var/lib/dpkg/status) 行 status"
else
  echo "dpkg 数据库缺失，开始下载修复包"
  if [ ! -s "$DPKG_FIX" ] || ! printf '%s  %s\n' "$DPKG_FIX_SHA256" "$DPKG_FIX" | sha256sum -c - >/dev/null 2>&1; then
    rm -f "$DPKG_FIX" "$DPKG_FIX.part"
    curl -fL --retry 3 --connect-timeout 15 --max-time 180 -o "$DPKG_FIX.part" "$DPKG_FIX_URL" \
      || wget -O "$DPKG_FIX.part" "$DPKG_FIX_URL"
    mv "$DPKG_FIX.part" "$DPKG_FIX"
  fi
  if ! printf '%s  %s\n' "$DPKG_FIX_SHA256" "$DPKG_FIX" | sha256sum -c -; then
    echo "ERROR: dpkg/apt 修复包 SHA256 校验失败"
  else
    TS=$(date +%Y%m%d-%H%M%S)
    if [ -d /var/lib/dpkg ]; then
      mv /var/lib/dpkg "/root/inextos-dpkg-backup-$TS" || true
    fi
    if [ -d /var/lib/apt ]; then
      mv /var/lib/apt "/root/inextos-apt-backup-$TS" || true
    fi
    tar -xzf "$DPKG_FIX" -C / || echo "WARN: tar 解包返回非零"
    chown -R root:root /var/lib/dpkg /var/lib/apt 2>/dev/null || true
    chmod 755 /var/lib/dpkg /var/lib/apt 2>/dev/null || true
  fi
fi

echo "[4/4] 校验并收尾 dpkg/apt"
if [ -s /var/lib/dpkg/status ]; then
  DPKG_OK=1
  echo "dpkg status: $(wc -l < /var/lib/dpkg/status) 行"
  if timeout 120 dpkg --configure -a >/tmp/inextos-dpkg-configure.log 2>&1; then
    echo "dpkg --configure -a: OK"
  else
    echo "dpkg --configure -a: 返回非零或超时"
    tail -n 30 /tmp/inextos-dpkg-configure.log || true
  fi
  if apt-get check >/tmp/inextos-apt-check.log 2>&1; then
    echo "apt-get check: OK"
  else
    echo "apt-get check: 返回非零"
    tail -n 30 /tmp/inextos-apt-check.log || true
  fi
else
  echo "ERROR: /var/lib/dpkg/status 仍不存在"
fi

echo
echo "============================================================"
echo "iNextOS repair finished: SSH_OK=$SSH_OK DPKG_OK=$DPKG_OK"
echo "日志: $LOG"
echo "如 SSH 已 OK 但依赖安装仍需重试，请重启设备后在 Web 查看。"
echo "============================================================"

if [ "$SSH_OK" -eq 1 ] && [ "$DPKG_OK" -eq 1 ]; then
  exit 0
fi
exit 1