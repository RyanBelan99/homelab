#!/bin/bash
# Server bootstrap (Ubuntu Server on a Raspberry Pi): k3s, Tailscale, hardening. Safe to
# re-run; re-run after a worker joins or an app is added. Usage: sudo ./server.sh
# STOP_BEFORE_K3S=1 prepares the host only (for restoring k3s from a backup first).
# Runs as a systemd job so a dropped SSH session can't interrupt it.
set -euo pipefail

if [ "${1:-}" != --run ]; then
  [ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
  systemd-run --unit=homelab-server --collect --setenv=ADMIN="${SUDO_USER:?run with sudo}" \
    --setenv=STOP_BEFORE_K3S="${STOP_BEFORE_K3S:-0}" \
    /bin/bash "$(readlink -f "$0")" --run
  exec journalctl -f -n 50 -o cat -u homelab-server
fi

VPN_CIDR=10.5.5.0/24              # router WireGuard VPN, allowed like the LAN; empty to skip
POD_CIDR=10.42.0.0/16             # k3s defaults
SERVICE_CIDR=10.43.0.0/16
K3S_VERSION=v1.36.2+k3s1          # pinned so a rebuild restores onto the same version

# Wait up to 15 minutes for a running unattended-upgrades instead of failing on the dpkg lock.
apt-get() { command apt-get -o DPkg::Lock::Timeout=900 "$@"; }

# shellcheck disable=SC1091
. /etc/os-release                 # ID (ubuntu) for the banner below

IFACE=$(ip route show default | awk '{print $5; exit}')
IP=$(ip -4 -o addr show dev "$IFACE" | awk '{print $4}' | cut -d/ -f1 | head -1)
LAN=$(ip -4 route show dev "$IFACE" scope link proto kernel | awk '{print $1; exit}')
# Kubernetes and Tailscale use the lowercase hostname (CentralPI -> centralpi).
NODE=$(hostname | tr '[:upper:]' '[:lower:]')
echo "== $(hostname) ($ID): $IP on $IFACE, LAN $LAN, admin $ADMIN =="

# k3s needs the cgroup v2 memory controller; Ubuntu's Raspberry Pi kernel has it on.
grep -qw memory /sys/fs/cgroup/cgroup.controllers || { echo "no cgroup memory controller: k3s can't run" >&2; exit 1; }

# The host must not resolve through the Pi-hole pod it runs. The address stays on DHCP
# (the router reserves it); only DHCP's DNS servers are ignored.
echo "== host DNS =="
# netplan merges this over the installer's file for the same interface.
cat > /etc/netplan/60-homelab-dns.yaml <<EOF
network:
  version: 2
  ethernets:
    $IFACE:
      dhcp4: true
      # The router reserves the address by MAC; netplan would send a DUID instead.
      dhcp-identifier: mac
      dhcp4-overrides: {use-dns: false}
      dhcp6: true
      dhcp6-overrides: {use-dns: false}
      nameservers:
        addresses: [1.1.1.1, 9.9.9.9]
EOF
chmod 600 /etc/netplan/60-homelab-dns.yaml
netplan generate && netplan apply
# Skip resolved's 127.0.0.53 stub, so the host resolves straight through the upstream list
# and never depends on Pi-hole, which runs on this host (k3s, Cilium's install job).
ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf

# No real-time clock: a fresh image boots with an old clock, and apt rejects "not yet valid"
# lists until NTP (reachable only now that DNS works) has set it.
echo "== clock =="
for _ in $(seq 60); do
  [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = yes ] && break
  sleep 2
done
[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = yes ] || echo "warning: clock not synchronized yet: $(date)"

echo "== ssh =="
# Modern algorithms only: Ed25519 host key, no SHA-1 or 64-bit MACs. Key exchange and ciphers
# keep OpenSSH's defaults, which already prefer post-quantum key exchange.
cat > /etc/ssh/sshd_config.d/20-hardening.conf <<'EOF'
X11Forwarding no
PermitRootLogin no
HostKey /etc/ssh/ssh_host_ed25519_key
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,umac-128-etm@openssh.com
EOF
# Ubuntu socket-activates ssh, so a plain reload fails while it is idle.
sshd -t && systemctl try-reload-or-restart ssh

echo "== upgrade =="
# A fresh install refreshes its package lists in the background at first boot; the dpkg lock
# timeout above doesn't cover that lock, so retry.
for _ in $(seq 30); do apt-get update && break; sleep 10; done
DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confold full-upgrade
DEBIAN_FRONTEND=noninteractive apt-get -y autoremove --purge
apt-get install -y chrony ufw ethtool

echo "== apparmor: containers in containerd's own profile =="
# Ubuntu 26.04 restricts unprivileged unconfined processes, so runc's switch into containerd's
# profile becomes a stack (cri-containerd.apparmor.d//&unconfined) that the profile's signal
# rules don't match: processes in a container can't signal each other (rsync, and so the
# CrowdSec agent, hangs). Before k3s, since containers keep the label they started with.
if [ -e /proc/sys/kernel/apparmor_restrict_unprivileged_unconfined ]; then
  echo 'kernel.apparmor_restrict_unprivileged_unconfined = 0' > /etc/sysctl.d/20-apparmor.conf
  sysctl -p /etc/sysctl.d/20-apparmor.conf >/dev/null
fi

if [ "$STOP_BEFORE_K3S" = 1 ]; then
  echo "== host ready; restore k3s, then re-run without STOP_BEFORE_K3S =="
  exit 0
fi

echo "== k3s (Traefik, ServiceLB, flannel and the policy controller off: the chart installs Traefik and Cilium) =="
# Flags live here, not in the systemd unit, so a rebuild or a second server can copy them.
# Cilium (chart/templates/cilium.yaml) is the pod network and policy engine; kube-proxy stays.
install -d -m 755 /etc/rancher/k3s
cat > /etc/rancher/k3s/config.yaml <<EOF
disable: [traefik, servicelb]
flannel-backend: none
disable-network-policy: true
write-kubeconfig-mode: "0600"
EOF
# Encrypt Secrets in the datastore. secretbox: authenticated, and fast on the Pi, whose CPU has no
# AES instructions. On a cluster that started without it, the flag alone encrypts only Secrets
# written from then on, so leave it off until the migration (docs/host-config.md) has begun.
if ! command -v k3s >/dev/null || [ -s /var/lib/rancher/k3s/server/cred/encryption-config.json ]; then
  cat >> /etc/rancher/k3s/config.yaml <<EOF
secrets-encryption: true
secrets-encryption-provider: secretbox
EOF
else
  echo "warning: Secrets are NOT encrypted in the datastore; see 'Secrets encryption' in docs/host-config.md" >&2
fi
# The drop-in applies from the next boot; daemon-reload doesn't restart a running k3s.
install -d -m 755 /etc/systemd/system/k3s.service.d
cat > /etc/systemd/system/k3s.service.d/10-wait-for-clock.conf <<'EOF'
# The Pi has no real-time clock: containers started before NTP sets the time get old
# timestamps, and the kubelet then loses track of them. chrony-wait gives up after 180 s,
# so k3s still starts without internet.
[Unit]
Wants=chrony-wait.service time-sync.target
After=chrony-wait.service time-sync.target
EOF
systemctl daemon-reload
systemctl enable chrony-wait.service
if ! command -v k3s >/dev/null; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$K3S_VERSION" sh -s - server
  # Not Ready until Cilium runs (the chart, or a restored datastore's HelmChart): wait for the API.
  until k3s kubectl get nodes >/dev/null 2>&1; do sleep 5; done
fi
install -d -m 700 -o "$ADMIN" -g "$ADMIN" "/home/$ADMIN/.kube"
install -m 600 -o "$ADMIN" -g "$ADMIN" /etc/rancher/k3s/k3s.yaml "/home/$ADMIN/.kube/config"

echo "== firewall: LAN and VPN reach only ssh, k3s API, DNS, Traefik =="
for net in $LAN $VPN_CIDR; do
  ufw allow from "$net" to any port 22 proto tcp comment ssh
  ufw allow from "$net" to any port 6443 proto tcp comment 'k3s API'
  ufw allow from "$net" to any port 53 comment dns
  ufw allow from "$net" to any port 80 proto tcp comment traefik
done
# Public HTTPS (the router forwards 443 here); port 80 stays off the internet (LAN, VPN, tailnet).
ufw allow 443/tcp comment 'traefik public https'
ufw allow from "$POD_CIDR" comment 'k3s pods'
ufw allow from "$SERVICE_CIDR" comment 'k3s services'
# Native routing: pod traffic crosses FORWARD, whose default is DROP.
ufw route allow from "$POD_CIDR" comment 'pods (native routing)'
ufw route allow to "$POD_CIDR" comment 'pods (native routing)'
for worker in $(k3s kubectl get nodes -l '!node-role.kubernetes.io/control-plane' \
    -o jsonpath='{.items[*].status.addresses[?(@.type=="InternalIP")].address}'); do
  ufw allow from "$worker" to any port 10250 proto tcp comment 'k3s agent kubelet'
  ufw allow from "$worker" to any port 4240 proto tcp comment 'cilium health'
  ufw allow from "$worker" to any port 4244 proto tcp comment 'hubble relay'
done

echo "== tailscale: subnet router + exit node =="
command -v tailscale >/dev/null || curl -fsSL https://tailscale.com/install.sh | sh
printf 'net.ipv4.ip_forward = 1\nnet.ipv6.conf.all.forwarding = 1\n' > /etc/sysctl.d/99-tailscale.conf
sysctl -p /etc/sysctl.d/99-tailscale.conf >/dev/null
ufw allow in on tailscale0 comment tailscale
ufw route allow in on tailscale0 out on "$IFACE" comment 'tailscale subnet route + exit node'
ufw allow 41641/udp comment 'tailscale direct'
# Tailscale SNAT is off so pods see real tailnet IPs; masquerade only traffic leaving the LAN interface.
if ! grep -q tailscale-masquerade /etc/ufw/before.rules; then
  sed -i "1i # tailscale-masquerade\n*nat\n:POSTROUTING ACCEPT [0:0]\n-A POSTROUTING -s 100.64.0.0/10 -o $IFACE -j MASQUERADE\nCOMMIT\n" /etc/ufw/before.rules
fi
ufw --force enable
ufw reload
# UDP GRO forwarding for subnet-router throughput; networkd-dispatcher re-applies it whenever
# the interface becomes routable.
command -v networkd-dispatcher >/dev/null || apt-get install -y networkd-dispatcher
install -d -m 755 /etc/networkd-dispatcher/routable.d
cat > /etc/networkd-dispatcher/routable.d/50-tailscale-gro <<EOF
#!/bin/sh
[ "\$IFACE" = $IFACE ] && ethtool -K $IFACE rx-udp-gro-forwarding on rx-gro-list off
exit 0
EOF
chmod 755 /etc/networkd-dispatcher/routable.d/50-tailscale-gro
ethtool -K "$IFACE" rx-udp-gro-forwarding on rx-gro-list off
# First run prints a login URL here.
# Every non-default setting must be restated, or tailscale up refuses to change anything.
# --operator lets the admin user run tailscale serve without sudo.
tailscale up --hostname="$NODE" --operator="$ADMIN" \
  --advertise-tags=tag:homelab --advertise-routes="$LAN" --advertise-exit-node \
  --snat-subnet-routes=false --accept-dns=false
# Ubuntu's unattended upgrades don't cover Tailscale's repo, and this host faces the internet.
tailscale set --auto-update

echo "== tailscale services: one per app route =="
# shellcheck disable=SC2016  # literal backtick in Traefik's Host(`...`) / HostRegexp(`^...`) rules
# Only routes on the LAN entrypoint (web); public routes on websecure are not tailnet Services.
for host in $(k3s kubectl get ingressroute -A \
    -o jsonpath='{range .items[?(@.spec.entryPoints[0]=="web")]}{.spec.routes[0].match}{"\n"}{end}' 2>/dev/null \
    | grep -oE 'Host(Regexp)?\(`\^?[a-z0-9-]+' | sed -E 's/.*`\^?//' | sort -u); do
  tailscale serve --service="svc:$host" --https=443 "http://$IP:80" \
    || echo "svc:$host: add it to the policy's autoApprovers and grants (docs/tailscale-policy.hujson), then the admin console's Services page, then re-run"
done

[ -f /var/run/reboot-required ] && echo "== done; reboot for the new kernel ==" || echo "== done =="
