# 📥 0007. Usenet (SABnzbd + Prowlarr) behind per-app gluetun ProtonVPN kill switches

- **Status:** Accepted (2026-11-18). Supersedes qBittorrent and torrents (6235219, 2026-11-09).
- **Date:** 2026-11-18 (95666f4); per-app gluetun sidecars since 2026-11-09 (6235219)

## 🧭 Context

- Downloads started as qBittorrent with a gluetun native sidecar: WireGuard to ProtonVPN, kill
  switch, DNS through the tunnel, and Proton's new forwarded port pushed into qBittorrent on every
  reconnect. Prowlarr got its own gluetun with a separate WireGuard config (6235219).
- Torrents had recorded costs: seeding took about 2 Mbps of the upload that remote streams need, so
  qBittorrent was capped at 60 KiB/s, and Prowlarr carried a FlareSolverr-compatible solver sidecar
  (512Mi request, 2Gi limit), by then unused, for Cloudflare-protected indexers (95666f4).
- Reason not recorded at the time for moving from torrents to Usenet; the commit records only what
  changed.

## ✅ Decision

- SABnzbd replaces qBittorrent. Prowlarr holds two Newznab indexers, no torrent indexers and no
  indexer proxies, and syncs them to Radarr and Sonarr; SABnzbd is their only download client.
- SABnzbd and Prowlarr each run gluetun as a native sidecar (`homelab.gluetun` in `_helpers.tpl`).
  The pod's containers share its network, so its firewall is the kill switch. DNS goes through the
  tunnel (`dnsPolicy: None`, `127.0.0.1`); `FIREWALL_INPUT_PORTS` opens only the app's port and
  `FIREWALL_OUTBOUND_SUBNETS` only the LAN, pod and service ranges.
- One ProtonVPN WireGuard config per tunnel (`secrets.vpn.sabnzbd`, `secrets.vpn.prowlarr`):
  "tunnels sharing a key drop each other" (`secrets.example.yaml`).
- SABnzbd has no login of its own: Keycloak forward auth is the gate, and its network policy admits
  only Traefik, Homepage, Radarr, Sonarr and Prowlarr.

## ⚖️ Alternatives considered

- Keep qBittorrent and torrents: the setup this replaced. No other alternative is recorded.

## 📈 Consequences

- Good: no seeding competing with remote streams, no forwarded-port hook, and no Cloudflare solver
  ("Usenet indexers use an API key"). A dropped tunnel cuts the app off instead of leaking.
- Good: SABnzbd shares the `/data` claim with Radarr and Sonarr, so imports are a rename.
- Given up: a Usenet provider plan and indexer accounts; the provider login lives in SABnzbd's own
  config, outside the chart (`docs/host-config.md`).
- Given up: gluetun's DNS can't resolve cluster names, so Prowlarr reaches Radarr and Sonarr through
  `hostAliases` and pinned Service ClusterIPs.
- Each tunnel is another Proton WireGuard device and Secret; gluetun needs `NET_ADMIN` and
  `/dev/net/tun`. SABnzbd's `local_ranges` need a re-check when pod ranges change.

## 🔗 References

- `chart/templates/sabnzbd.yaml`, `chart/templates/prowlarr.yaml`, `chart/templates/_helpers.tpl`
- `chart/values.yaml` (`apps.sabnzbd`, `apps.prowlarr`), `secrets.example.yaml`
- `docs/host-config.md` (App settings outside the chart), `chart/templates/networkpolicies.yaml`
- Commits: 6235219, 95666f4, d27755e
