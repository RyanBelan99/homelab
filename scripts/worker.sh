#!/bin/bash
# Worker bootstrap (Ubuntu Server on an x86 mini PC): media drive, app folders, k3s agent,
# hardening. Safe to re-run; re-run after plugging in the media drive. Keep this SSH session
# open until a fresh one works.
# Usage: sudo SERVER=<server-ip> K3S_TOKEN=<server node-token> ./worker.sh
#   (token: sudo cat /var/lib/rancher/k3s/server/node-token on the server; first run only)
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }

ADMIN=${SUDO_USER:?run with sudo}
VPN_CIDR=10.5.5.0/24              # router WireGuard VPN, allowed like the LAN; empty to skip
POD_CIDR=10.42.0.0/16             # k3s defaults
SERVICE_CIDR=10.43.0.0/16
MEDIA_LABEL=homelab-media         # ext4 label of the media drive (docs/host-config.md)

# Wait up to 15 minutes for a running unattended-upgrades instead of failing on the dpkg lock.
apt-get() { command apt-get -o DPkg::Lock::Timeout=900 "$@"; }

# The server's version, from the one place that pins it: an agent must not be newer than its server.
K3S_VERSION=$(sed -n 's/^K3S_VERSION=\([^ ]*\).*/\1/p' "$(dirname "$(readlink -f "$0")")/server.sh")
: "${K3S_VERSION:?no K3S_VERSION in server.sh; keep both scripts in the same folder}"
# A re-run reads the server's address from the installed agent.
AGENT_ENV=/etc/systemd/system/k3s-agent.service.env
if [ -z "${SERVER:-}" ] && [ -f "$AGENT_ENV" ]; then
  SERVER=$(sed -nE "s|^K3S_URL='?https://([^:']+):.*|\1|p" "$AGENT_ENV")
fi
: "${SERVER:?set SERVER=<server-ip>}"
if ! command -v k3s >/dev/null; then : "${K3S_TOKEN:?set K3S_TOKEN}"; fi

IFACE=$(ip route show default | awk '{print $5; exit}')
IP=$(ip -4 -o addr show dev "$IFACE" | awk '{print $4}' | cut -d/ -f1 | head -1)
LAN=$(ip -4 route show dev "$IFACE" scope link proto kernel | awk '{print $1; exit}')
echo "== $(hostname): $IP on $IFACE, LAN $LAN, server $SERVER, admin $ADMIN =="

echo "== ssh: keys only =="
[ -s "/home/$ADMIN/.ssh/authorized_keys" ] || { echo "add an SSH key for $ADMIN first" >&2; exit 1; }
# 10- sorts before the installer's 50-cloud-init.conf, and sshd keeps the first value it reads.
# HostKey and MACs match server.sh: Ed25519 only, no SHA-1 or 64-bit MACs.
cat > /etc/ssh/sshd_config.d/10-hardening.conf <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
X11Forwarding no
HostKey /etc/ssh/ssh_host_ed25519_key
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,umac-128-etm@openssh.com
EOF
chmod 600 /etc/ssh/sshd_config.d/10-hardening.conf
# Ubuntu socket-activates ssh, so a plain reload fails while it is idle.
sshd -t && systemctl try-reload-or-restart ssh

echo "== upgrade, then daily security updates without reboots =="
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confold full-upgrade
DEBIAN_FRONTEND=noninteractive apt-get install -y ufw curl unattended-upgrades
printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' \
  > /etc/apt/apt.conf.d/20auto-upgrades

echo "== apparmor: containers in containerd's own profile =="
# Same fix as server.sh: without it the CrowdSec agent hangs on Ubuntu 26.04 (docs/host-config.md).
if [ -e /proc/sys/kernel/apparmor_restrict_unprivileged_unconfined ]; then
  echo 'kernel.apparmor_restrict_unprivileged_unconfined = 0' > /etc/sysctl.d/20-apparmor.conf
  sysctl -p /etc/sysctl.d/20-apparmor.conf >/dev/null
fi

echo "== app folders and the media drive =="
mkdir -p /mnt/config /mnt/data
chown "$ADMIN:$ADMIN" /mnt/config
if ! mountpoint -q /mnt/data; then
  [ -z "$(ls -A /mnt/data)" ] || { echo "/mnt/data holds files but isn't the media drive: move them first" >&2; exit 1; }
  # Nothing can write under the empty mount point, so a missing drive can't fill the system disk.
  chattr +i /mnt/data
fi
# nofail: the node still boots without the drive.
grep -q "^LABEL=$MEDIA_LABEL " /etc/fstab \
  || echo "LABEL=$MEDIA_LABEL /mnt/data ext4 noatime,nofail,x-systemd.device-timeout=30s 0 2" >> /etc/fstab
# Pods that start before the mount would keep seeing the empty folder.
install -d -m 755 /etc/systemd/system/k3s-agent.service.d
printf '[Unit]\nAfter=mnt-data.mount\n' > /etc/systemd/system/k3s-agent.service.d/media-drive.conf
systemctl daemon-reload
if [ -e "/dev/disk/by-label/$MEDIA_LABEL" ]; then
  mountpoint -q /mnt/data || mount /mnt/data
  mkdir -p /mnt/data/media /mnt/data/usenet/incomplete /mnt/data/usenet/complete
  chown "$ADMIN:$ADMIN" /mnt/data /mnt/data/media \
    /mnt/data/usenet /mnt/data/usenet/incomplete /mnt/data/usenet/complete
else
  echo "warning: no drive labeled $MEDIA_LABEL: the media apps wait for it. Format it (docs/host-config.md), then re-run" >&2
fi

echo "== firewall: LAN and VPN reach only ssh; the server reaches the kubelet and Cilium =="
for net in $LAN $VPN_CIDR; do
  ufw allow from "$net" to any port 22 proto tcp comment ssh
done
ufw allow from "$SERVER" to any port 10250 proto tcp comment 'kubelet'
ufw allow from "$SERVER" to any port 4240 proto tcp comment 'cilium health'
ufw allow from "$SERVER" to any port 4244 proto tcp comment 'hubble relay'
ufw allow from "$POD_CIDR" comment 'k3s pods'
ufw allow from "$SERVICE_CIDR" comment 'k3s services'
# Native routing: pod traffic crosses FORWARD, whose default is DROP.
ufw route allow from "$POD_CIDR" comment 'pods (native routing)'
ufw route allow to "$POD_CIDR" comment 'pods (native routing)'
ufw --force enable
ufw reload

echo "== k3s agent =="
install -d -m 755 /etc/rancher/k3s
# nonroot-devices: Jellyfin runs as the admin user and opens the GPU the device plugin gives it.
cat > /etc/rancher/k3s/config.yaml <<EOF
node-ip: $IP
nonroot-devices: true
EOF
if ! command -v k3s >/dev/null; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$K3S_VERSION" K3S_URL="https://$SERVER:6443" \
    K3S_TOKEN="$K3S_TOKEN" sh -s - agent
  echo "joined; re-run server.sh so the server's firewall admits this node"
fi

[ -e /dev/dri/renderD128 ] || echo "warning: no /dev/dri/renderD128: Jellyfin needs the Intel GPU to start" >&2
[ -f /var/run/reboot-required ] && echo "== done; reboot for the new kernel ==" || echo "== done =="
