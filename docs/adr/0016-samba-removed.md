# 🗑️ 0016. Samba removed

- **Status:** Accepted (2026-11-19). Withdraws the Samba file share that ran since the first commit
  (17d9d1e, 2026-07-20).
- **Date:** 2026-11-19 (7537578)

## 🧭 Context

- Samba was one of the two original services: the first commit (17d9d1e) moved the Pi's native
  Samba into k3s as the `NetworkStorage` share on port 445, beside Pi-hole. a9a6cfe (2026-08-13)
  moved it to `hostNetwork` so discovery (Avahi, WSDD2, NetBIOS) and direct SMB reached LAN clients.
- By November it ran in the `nas` namespace, pinned to the server, with its share folder as a
  node-bound volume (`nasShare`), a Secret, a Homepage tile, a ufw rule for 445 from the LAN and
  router VPN, and an admin grant for `tcp:445` in the Tailscale policy.
- The reason for removal is recorded in 7537578: the share was unused, with no connections in 30
  days.

## ✅ Decision

Remove Samba entirely (7537578):

- `chart/templates/samba.yaml`, its Secret, its `storage.volumes` entry and `paths.nasShare` are
  deleted from the chart.
- The Homepage tile is gone; the Infrastructure group drops to Pi-hole and ddns-updater.
- Port 445 is closed: `tcp:445` leaves the admins' grant in `docs/tailscale-policy.hujson`, and
  `server.sh` stops opening it.
- `server.sh` deleted the old 445 ufw rule on hosts that still had it. That one-time cleanup line
  was later dropped when the 2026-11-25 settings audit was applied (`pi-ufw-lan-vpn-ports`,
  0cf8f89).

## ⚖️ Alternatives considered

- Keep the share running unused. Not chosen; the commit gives disuse as the only reason. No
  replacement file share is recorded.

## 📈 Consequences

- Good: one less service and Secret, and port 445 is closed to the LAN, the router VPN and the
  tailnet. The LAN and VPN now reach only ssh, the k3s API, DNS and Traefik (`server.sh`).
- Good: no chart template uses `hostNetwork` any more; Samba's discovery broadcasts were the reason
  for it (a9a6cfe).
- Given up: there is no network file share on the LAN. What happened to the share's data is not
  recorded.
- The 445 cleanup line was a one-time migration; the reviewers disagreed on when to drop it (judge
  A: now, judge B: later), and the owner dropped it (`pi-ufw-lan-vpn-ports`).

## 🔗 References

- `docs/settings-audit-2026-11-25.md` (`pi-ufw-lan-vpn-ports`), `docs/tailscale-policy.hujson`,
  `scripts/server.sh`
- Commits: 17d9d1e (Samba in k3s), a9a6cfe (hostNetwork), d27755e (share as node-bound volume),
  7537578 (removed), 0cf8f89 (445 cleanup line dropped)
