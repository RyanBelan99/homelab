# 🍓 Rebuild the server on Ubuntu (Phase 3a)

Why: Cilium needs a kernel with BTF; Raspberry Pi OS's has none, Ubuntu's Raspberry Pi kernel
does. Done on 2026-11-24: the server boots **Ubuntu Server 26.04.1 LTS from its SD card**, restored
as the same cluster (the Cilium cutover followed on 2026-11-25: [cilium-cutover.md](cilium-cutover.md)). The same
steps rebuild it from scratch on any boot media.

Expect the whole front door down while the Pi is: Traefik (home.arpa, tailscale serve, public
HTTPS), the k3s API, Pi-hole, CrowdSec, the subnet router and both exit nodes. Pods on the worker
keep running; nothing reaches them. About an hour. Every `server.sh` run is safe to repeat.

## ⚠️ Traps (each one bit once)

- **Imager's list:** pick **"Ubuntu Server 26.04.1 (64-bit)"**. 26.10 is short-term (and its
  network never came up), 24.04.5 is an older kernel and boot chain. Check after flashing: the
  boot partition has `autoboot.txt` and `current/vmlinuz` is kernel 7.0.
- **Imager writes `sudo: null` and an unknown password** when none is given: edit `user-data`
  (step P2), or nothing can use sudo.
- **The first boot has no network.** `netplan-configure` runs before cloud-init writes
  `/etc/netplan/50-cloud-init.yaml`. Power-cycle once after ~4 minutes; the second boot is online.
- **Two disks labeled `writable`** (two Ubuntu installs): the kernel mounts root by label. Only
  one Ubuntu disk attached while booting.
- **Restore before anything starts k3s.** The backup holds the datastore and app databases as
  staged copies; until `cp -a /var/backups/homelab/sqlite/. /` has run, a starting k3s makes an
  empty datastore and Pi-hole a new database, and the copy then lands under running processes
  (one malformed Pi-hole database, and a datastore that had to be restored again). The full
  `server.sh` installs and starts k3s: never run it before step 6.
- **Tailscale's identity goes back before the full `server.sh` run**, or Tailscale logs in as a
  new machine (`centralpi-1`).
- After restoring an older datastore, restart `deploy/observability`: kube-state-metrics keeps
  objects from before the rollback and alerts on them.
- **Undo P4 (step 10).** While `1.1.1.1` stays a Tailscale nameserver, any Pi-hole blip sends
  lookups there, and it answers that `home.arpa` doesn't exist; Macs cache that for hours.

## ✅ Before the window

| # | Who | Step |
|---|---|---|
| P1 | You | Flash the boot media with Raspberry Pi Imager: Raspberry Pi 4, Ubuntu Server 26.04.1 (64-bit). OS customisation: hostname `centralpi`, user: your admin account (the `ADMIN` below), SSH with your public key only, no Wi-Fi, time zone America/Los_Angeles |
| P2 | Me | On its `system-boot` partition: `network-config` gets `dhcp-identifier: mac` under `eth0:` (the router reserves .34 by MAC); `user-data` gets `lock_passwd: true`, no `passwd:`, `sudo: "ALL=(ALL) NOPASSWD:ALL"`, `groups: [adm, sudo, users]`. Validate both as YAML |
| P3 | You | The restic password (`backup.resticPassword`) is in your password manager |
| P4 | You | DNS that doesn't need the Pi (or the Mac, and Claude, lose lookups): Tailscale admin > DNS, `1.1.1.1` as a second global nameserver; Mac Wi-Fi DNS `1.1.1.1`; worker `nmcli con mod "Wired connection 1" ipv4.dns "192.168.0.34 1.1.1.1"` |

## ⏱️ The window

0. **Me:** tell other sessions, hold `helm upgrade`s. Run `backup-centralpi` and
   `backup-centralbook`, note the server's snapshot ID. `kubectl cordon centralpi`.
1. **Me, on the old system:** stop k3s and archive what the backup doesn't hold:
   ```bash
   sudo systemctl stop k3s
   sudo tar --numeric-owner -czpf ~/pi-host-state.tar.gz /var/lib/tailscale /etc/ssh/ssh_host_* /etc/ufw /etc/sysctl.d/99-tailscale.conf /etc/sysctl.d/20-apparmor.conf
   ```
   Copy it to the Mac (`backups/`), compare checksums, `sudo systemctl poweroff`.
   (Not `k3s-killall.sh`: it clears Tailscale's advertised routes.)
2. **You:** swap boot media (only one Ubuntu disk attached; the backup stick can stay), power on.
   After ~4 minutes, power-cycle once (first-boot trap).
3. **Me:** SSH in (fresh host key until step 5). **Kernel gate**, must pass or roll back:
   ```bash
   ls /sys/kernel/btf/vmlinux
   grep -E '^CONFIG_(DEBUG_INFO_BTF|ARM64_VA_BITS_48|SCHEDSTATS|BPF_SYSCALL|CGROUP_BPF)=' /boot/config-$(uname -r)
   sudo modprobe wireguard && lsmod | grep -E '^wireguard'
   modinfo -F filename cls_bpf sch_ingress xt_set ip_set_hash_ip xt_comment xt_addrtype xt_CT
   grep -ow memory /sys/fs/cgroup/cgroup.controllers; findmnt -no SOURCE /; ip -4 addr show eth0
   ```
4. **Me:** copy `scripts/server.sh` to `~/server.sh`, run host preparation only (as a systemd job,
   so a network change can't cut it off), and wait for `== host ready` with no `== k3s` line:
   ```bash
   sudo systemd-run --unit=homelab-server --collect --setenv=ADMIN=<admin user> --setenv=STOP_BEFORE_K3S=1 /bin/bash ~/server.sh --run
   ```
   A new kernel (`/var/run/reboot-required`): reboot, kernel gate again.
5. **Me:** put back Tailscale's identity and the SSH host keys (before Tailscale is installed):
   ```bash
   sudo tar --numeric-owner -xzpf ~/pi-host-state.tar.gz -C / var/lib/tailscale etc/ssh && sudo systemctl restart ssh
   ```
6. **You** (restic asks for the password): restore, **all of it, before step 7**:
   ```bash
   command -v k3s && echo "STOP: k3s is installed"
   sudo apt-get install -y restic
   sudo mkdir -p /media/backup && sudo mount -o ro LABEL=homelab-backup /media/backup
   sudo restic -r /media/backup/centralpi snapshots --no-lock
   sudo restic -r /media/backup/centralpi restore --no-lock <snapshot-id> --target / --include /var/lib/rancher/k3s --include /etc/rancher --include /mnt/config --include /var/backups/homelab
   sudo rm -f /var/lib/rancher/k3s/server/db/state.db-wal /var/lib/rancher/k3s/server/db/state.db-shm
   sudo cp -a /var/backups/homelab/sqlite/. /
   sudo umount /media/backup
   ```
7. **Me:** the full run (installs k3s v1.36.2 on the restored datastore, Tailscale with its
   restored identity, the firewall, the Tailscale Services):
   ```bash
   sudo systemd-run --unit=homelab-server --collect --setenv=ADMIN=<admin user> --setenv=STOP_BEFORE_K3S=0 /bin/bash ~/server.sh --run
   ```
8. **Me, kubectl over SSH on the Pi:** both nodes Ready; `kubectl uncordon centralpi`; delete the
   backup jobs that were mid-run in the snapshot; `kubectl -n traefik rollout restart
   deploy/traefik` once in-cluster DNS works (its CrowdSec plugin downloads at start); restart
   `deploy/observability`.
9. **Me:** smoke test: `kubectl get ciliumnode centralpi -o jsonpath='{.spec.addresses[?(@.type=="CiliumInternalIP")].ip}'`
   equals `network.podGateway` (else set it and `helm upgrade`), `dig @192.168.0.34`, home.arpa, the Tailscale Services, public HTTPS,
   `ssh pi`, kubectl through the Tailscale operator, both CrowdSec agents 1/1, a `backup-centralpi`
   run, Grafana alerts quiet. The Tailscale console shows the same `centralpi`.
10. **You:** undo P4: remove `1.1.1.1` from Tailscale DNS; Mac `sudo networksetup -setdnsservers Wi-Fi Empty`;
    worker `sudo nmcli con mod "Wired connection 1" ipv4.dns "" && sudo nmcli con up "Wired connection 1"`.

## ↩️ Rollback

Power off, swap the previous boot media back in, power on: the old system and cluster come back
as they were at step 1 (`kubectl uncordon centralpi`; re-run any `helm upgrade` made since).
The host keys and Tailscale identity match, since step 5 restored them.
