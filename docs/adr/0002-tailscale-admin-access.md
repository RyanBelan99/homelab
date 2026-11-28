# 🔒 0002. Tailscale Services for admin access; only TCP 443 forwarded for public apps

- **Status:** Accepted (2026-11-18)
- **Date:** 2026-11-09 (Tailscale Services, 6235219); 2026-11-18 (router 443 forward, 1cc0594)

## 🧭 Context

Admin apps (the arrs, SABnzbd, Pi-hole, Keycloak, Grafana, Hubble) must be reachable away from
home without exposing them to the internet. All apps behind Traefik share one port, so a
port-based tailnet rule could not grant them one by one. Jellyfin and Seerr also need to work
for devices without Tailscale (the LG TV, family devices).

## ✅ Decision

- Tailscale runs on the server host as a subnet router (`192.168.0.0/24`) and exit node (`scripts/server.sh`).
- Each app route on Traefik's `web` entrypoint gets its own Tailscale Service,
  `https://<host>.<tailnet>`, published by `tailscale serve` to Traefik. Access is granted per app
  in `docs/tailscale-policy.hujson`: members get Jellyfin, Seerr, DNS and the ProtonVPN exit
  node; admins get everything.
- Admin apps set `route.lan: false` and are tailnet only. kubectl goes through the Tailscale operator.
- The router forwards only external TCP 443 to the server, for the public Jellyfin and Seerr names
  on `<publicDomain>` behind CrowdSec ([0003](0003-letsencrypt-dns01.md)). No port 80, no UPnP.

## ⚖️ Alternatives considered

- Tailscale Funnel for the public name (4ec2f4c, 2026-11-16): Jellyfin at `watch.<tailnet>`
  through an operator Ingress. Dropped two days later in 1cc0594; `docs/host-config.md` records
  that Funnel's shared relays stalled heavy streams.
- Per-port grants on the host's tailnet IP: could not tell apps apart behind Traefik's shared port.
- Other VPNs (the router's own WireGuard VPN `10.5.5.0/24` is still allowed in ufw): reason
  Tailscale was picked over them is not recorded at the time.

## 📈 Consequences

- Good: no admin app is reachable from the internet; access is per app and per person, by Tailscale identity.
- Good: one front door; Traefik trusts `X-Forwarded-For` only from the node, so apps see the real tailnet IP.
- Given up: each new app needs its Service in the policy and on the admin console's Services page
  *before* `server.sh` advertises it, or it stays unapproved until `tailscale serve clear`.
- Given up: one open port is an internet surface; it needs CrowdSec, rate limits and ddns-updater.
- Tailnet clients always count as remote in Jellyfin, so at home `jellyfin.home.arpa` avoids the bitrate cap.

## 🔗 References

- `docs/tailscale-policy.hujson`, `docs/host-config.md` (Tailscale admin console, Public HTTPS, CrowdSec)
- `scripts/server.sh` (tailscale and tailscale services blocks, ufw `443/tcp`), `chart/templates/routes.yaml`
- Commits: 6235219, 4ec2f4c (Funnel added), 1cc0594 (Funnel dropped, 443 forward)
