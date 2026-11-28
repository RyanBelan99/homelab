# 📌 0012. Pin chart and image versions, digests where it matters; some images still float

- **Status:** Accepted (2026-08-13); extended 2026-11-27
- **Date:** 2026-08-13 (a9a6cfe); Jellyfin and gluetun pinned 2026-11-27 (0cf8f89)

## 🧭 Context

- A `:latest` tag pulls whatever upstream ships when a pod is recreated. a9a6cfe pinned Pi-hole,
  unbound and Samba to their running digests "so pod recreation can't silently pull a different
  image".
- The 2026-11-25 settings audit split on `image-latest`. Judge B: any restart or reboot silently
  upgrades, "Jellyfin and arr DB migrations are one-way, and gluetun changes have broken VPN
  setups". Judge A: keep, low risk to float, and nightly backups cover the databases.

## ✅ Decision

- Charts installed by k3s's helm-controller are pinned in `values.yaml`: Traefik 41.7.1, CrowdSec
  0.24.3, Tailscale operator 1.104.4, Cilium 1.20.4; the CrowdSec bouncer plugin at v1.8.2. k3s's
  bundled Traefik is disabled "so the version is pinned here" (`traefik.yaml`).
- k3s is pinned in `server.sh` (`v1.36.2+k3s1`, "so a rebuild restores onto the same version");
  `worker.sh` installs whatever version the server reports.
- Most images use a version tag (Keycloak 26.8.1, Seerr v3.5.1, restic 0.19.1, Prometheus v3.15.1);
  0cf8f89 moved Jellyfin to 12.4 and the arr apps' gluetun to v3.41.3.
- Digests where it matters: Pi-hole and unbound (`:latest@sha256`, since a9a6cfe) and Dispatcharr
  (0.34.1, digest only). Dispatcharr's web and celery must run the same image, and an upgrade means
  reading the changelog for migrations (7d91bfa comment).
- Grafana dashboards are pinned to a grafana.com revision or a git commit.
- Still floating: the linuxserver Radarr, Sonarr, Prowlarr and SABnzbd images and Homepage, all on
  `:latest`. Reason not recorded at the time; the audit applied only the Jellyfin and gluetun pins
  and kept every other disagreement as is.

## ⚖️ Alternatives considered

- Float everything (the original state, and still the state of the linuxserver apps and Homepage),
  or pin every image (audit judge B, applied only in part).

## 📈 Consequences

- Good: rebuilds and restores land on known versions; no surprise one-way migrations in Jellyfin,
  Dispatcharr, Pi-hole or the VPN sidecars.
- Given up: every upgrade is a manual edit; the Pi-hole and unbound tags read `latest` but never move.
- Given up: the floating apps upgrade on any restart, node reboots included, and pull on every start,
  so the Cilium runbook's smoke test checks no worker pod is in ImagePullBackOff.
- A new image must also run on the worker's 16 KiB pages, where a bundled 4 KiB jemalloc crashes.

## 🔗 References

- `chart/values.yaml`, `chart/templates/traefik.yaml`, `scripts/server.sh`, `scripts/worker.sh`,
  `docs/settings-audit-2026-11-25.md` (`image-latest`, `image-pinned`), `docs/cilium-cutover.md` (W8)
- Commits: a9a6cfe, 7d91bfa, 7917cab, 0cf8f89
