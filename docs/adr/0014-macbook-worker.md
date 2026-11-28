# 💻 0014. A MacBook Pro M1 Pro on Fedora Asahi as the worker

- **Status:** Accepted (2026-11-09)
- **Date:** 2026-11-09 (6235219)

## 🧭 Context

Until PR #1 (6235219) the cluster was one Raspberry Pi 4 (`centralpi`) booting from an SD card.
That PR added the media stack (Jellyfin, a download client, Radarr, Sonarr, Prowlarr) and a second
node for "the heavy, disk-hungry apps", so they and `/mnt/data` live on its NVMe instead of the
Pi's SD card. Why this machine was chosen: reason not recorded at the time.

## ✅ Decision

- `centralbook`, a MacBook Pro M1 Pro on Fedora Asahi Remix Server, joins as a k3s agent
  (`nodes.worker` in `chart/values.yaml`). The media apps and `/mnt/data` live on its NVMe.
- The Pi stays the k3s server and front door, so every address keeps pointing at its LAN IP.
- `scripts/worker.sh` makes the laptop a server: charge limit 80% (`charge_control_end_threshold`),
  lid switch ignored in `/etc/systemd/logind.conf.d/lid.conf`, sleep, suspend, hibernate and
  hybrid-sleep targets masked.
- Power alerts: a one-minute systemd timer (`power-alert`) sends a Telegram message when AC is lost
  (reminder every 30 minutes) and when it is back. Since 7537578 Grafana's `on-battery` rule also
  alerts.
- Key-only SSH and daily Fedora security updates without reboot.

## ⚖️ Alternatives considered

- Keep the heavy apps on the Pi's SD card: the stated reason for the move was to get them and
  `/mnt/data` off it (6235219).
- No other hardware options are recorded.

## 📈 Consequences

- Good: the media stack runs on NVMe and an M1 Pro CPU; software x265 runs about 2.2x real time at
  1080p (`docs/host-config.md`).
- Given up: 16 KiB memory pages. Images that bundle a 4 KiB jemalloc crash here, so Dispatcharr runs
  the modular layout with a separate official Redis (7d91bfa, `chart/templates/dispatcharr.yaml`),
  and Cilium runs without Envoy, which is untested on 16 KiB pages (`cilium.yaml`,
  `docs/cilium-cutover.md`). New images must be tested on this node.
- Given up: no hardware transcoding on Linux; Jellyfin transcodes on the CPU.
- Given up: no auto power-on. At critical charge it shuts down cleanly but stays off until the lid
  opens, so a long power cut needs a person; hence the alerts.
- The battery acts as a UPS for short outages.
- SELinux is enforcing: the data folders carry the `container_file_t` label (`semanage` in
  `worker.sh`).

## 🔗 References

- `scripts/worker.sh`, `chart/values.yaml` (`nodes`, `on-battery` alert), `docs/host-config.md`
  ("Worker notes")
- `chart/templates/dispatcharr.yaml`, `chart/templates/cilium.yaml`, `docs/cilium-cutover.md`
- Commits: 6235219 (worker added, power alerts, hardening), 7d91bfa (16 KiB Redis workaround),
  7537578 (Grafana battery alert)
