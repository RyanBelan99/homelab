# 🍓 0004. Ubuntu Server 26.04 on the Pi

- **Status:** Accepted (2026-11-27)
- **Date:** 2026-11-27 (0cf8f89; `server.sh` prepared for Ubuntu in d29a4b7, 2026-11-18)

## 🧭 Context

The server, a Raspberry Pi 4, ran Raspberry Pi OS. The move to Cilium ([0005](0005-cilium.md))
needs a kernel with BTF; Raspberry Pi OS's kernel has none, Ubuntu's Raspberry Pi kernel does.

## ✅ Decision

- The server boots Ubuntu Server 26.04.1 LTS (64-bit) from its SD card, restored as the same
  cluster from the nightly backup. Done on 2026-11-24; the Cilium cutover followed on 2026-11-25
  ([0005](0005-cilium.md)).
- `scripts/server.sh` targets Ubuntu only: netplan host DNS pinned off Pi-hole, the AppArmor
  sysctl containers need, networkd-dispatcher for UDP GRO, k3s flags in `/etc/rancher/k3s/config.yaml`,
  k3s pinned to `v1.36.2+k3s1`, and `STOP_BEFORE_K3S=1` to prepare a host before a restore.
- A kernel gate (BTF, `DEBUG_INFO_BTF`, cgroup memory, BPF modules; `docs/pi-ubuntu-move.md`
  step 3) must pass, or roll back.

## ⚖️ Alternatives considered

- Stay on Raspberry Pi OS: superseded; no BTF, so no Cilium.
- Ubuntu 26.10: short-term, and its network never came up. Ubuntu 24.04.5: an older kernel and
  boot chain (`docs/pi-ubuntu-move.md`, Traps).

## 📈 Consequences

- Good: Cilium could run; the Raspberry Pi OS cleanup code (desktop, CUPS, Docker purge,
  cgroup boot flags) became dead and was flagged by the settings audit.
- Good: the restore kept the same Tailscale identity and SSH host keys, so the tailnet saw the same machine.
- Given up: Ubuntu 26.04 restricts unprivileged unconfined processes; containers could not signal
  each other and the CrowdSec agent hung, fixed by `kernel.apparmor_restrict_unprivileged_unconfined = 0`.
- Given up: an estimated hour of front-door downtime, and traps that each bit once (Imager's `sudo: null`,
  no network on first boot, restoring before k3s starts).
- Rollback is a boot-media swap back to the old system.

## 🔗 References

- `docs/pi-ubuntu-move.md`, `docs/host-config.md` (CrowdSec AppArmor note), `docs/settings-audit-2026-11-25.md`
- `scripts/server.sh`
- Commits: d29a4b7, 0cf8f89
