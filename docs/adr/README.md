# 🧾 Architecture decision records

Why the homelab is built the way it is: one short record per decision, in Nygard style (Status,
Context, Decision, Consequences) plus Alternatives considered and References. Facts come from the
repo and its git history; where the original reason was never written down, the record says so.

## 📋 Index

| # | Decision | Status | In one line |
|---|---|---|---|
| 0001 | [One Helm chart and one values file](0001-one-helm-chart.md) | Accepted (2026-11-09) | The whole cluster is one Helm release from `chart/`, configured by `values.yaml` and one gitignored secrets file, deployed by hand. |
| 0002 | [Tailscale Services for admin access; only TCP 443 forwarded for public apps](0002-tailscale-admin-access.md) | Accepted (2026-11-18) | Each app gets its own Tailscale Service with per-app grants; the router forwards only TCP 443 for the public names. |
| 0003 | [Let's Encrypt via DNS-01 on a free dynamic-DNS name](0003-letsencrypt-dns01.md) | Accepted (2026-11-18) | DuckDNS kept current by ddns-updater; Traefik gets one certificate for every public name by DNS-01, so port 80 stays closed. |
| 0004 | [Ubuntu Server 26.04 on the Pi](0004-ubuntu-on-the-pi.md) | Accepted (2026-11-27) | The server moves off Raspberry Pi OS to Ubuntu, whose kernel has the BTF that Cilium needs. |
| 0005 | [Cilium replaces flannel, the k3s policy controller and ServiceLB](0005-cilium.md) | Accepted (2026-11-27) | Cilium 1.20.4 with native routing and no Envoy; kube-proxy stays. |
| 0006 | [Cilium Node IPAM for LoadBalancer IPs](0006-node-ipam.md) | Accepted (2026-11-27) | LoadBalancer Services get their node's IP, as with ServiceLB, so Traefik and Pi-hole keep the server's LAN IP. |
| 0007 | [Usenet (SABnzbd + Prowlarr) behind per-app gluetun ProtonVPN kill switches](0007-usenet-behind-vpn.md) | Accepted (2026-11-18) | SABnzbd replaces qBittorrent; SABnzbd and Prowlarr each tunnel through their own gluetun sidecar. |
| 0008 | [restic to append-only REST server repositories, two copies, separate maintenance](0008-restic-append-only.md) | Accepted (2026-11-23) | Nightly encrypted restic snapshots of both nodes to a USB stick and the worker, through append-only REST servers. |
| 0009 | [Keycloak plus one shared oauth2-proxy (Redis sessions) for every admin app](0009-keycloak-shared-oauth2-proxy.md) | Accepted (2026-11-18) | One tailnet-only Keycloak and one oauth2-proxy guard every admin app; protecting an app is one name in `protect`. |
| 0010 | [CrowdSec bouncer only on the public names, fail-open, Telegram per ban](0010-crowdsec-public-only.md) | Accepted (2026-11-18) | CrowdSec checks only public routes, never trusted ranges, and keeps the last ban list if LAPI is down. |
| 0011 | [Pi-hole with an unbound sidecar forwarding only over DNS-over-TLS; OISD as the only list](0011-pihole-unbound-dot.md) | Accepted (2026-07-20); list choice amended 2026-11-27 | Pi-hole's only upstream is unbound, which forwards over TLS to Cloudflare and Quad9 with no plaintext fallback. |
| 0012 | [Pin chart and image versions, digests where it matters; some images still float](0012-version-pinning.md) | Accepted (2026-08-13); extended 2026-11-27 | Charts, k3s and most images are pinned by version; Pi-hole, unbound and Dispatcharr by digest. |
| 0013 | [Live TV channels by Dispatcharr's Automap Channelarr plugin](0013-livetv-automap-plugin.md) | Accepted (2026-11-27); supersedes `sync.py` (7d91bfa) | The CronJob only builds the playlists; a Dispatcharr plugin makes the channels, replacing the custom `sync.py`. |
| 0014 | [A MacBook Pro M1 Pro on Fedora Asahi as the worker](0014-macbook-worker.md) | Accepted (2026-11-09) | The media apps and `/mnt/data` run on a closed-lid MacBook with an 80% charge limit and power-loss alerts. |
| 0015 | [Node-bound local PersistentVolumes and default-deny ingress NetworkPolicies](0015-local-pvs-and-default-deny.md) | Accepted (2026-11-18) | Every app folder under `/mnt/config` and `/mnt/data` is a local PV pinned to its node; every app namespace denies ingress except listed flows. |
| 0016 | [Samba removed](0016-samba-removed.md) | Accepted (2026-11-19); withdraws the Samba share (17d9d1e) | The unused Samba share and port 445 are gone. |
| 0017 | [Audit every non-default setting with two independent reviewers](0017-two-reviewer-settings-audit.md) | Accepted (2026-11-27) | 313 non-default settings judged by two independent reviewers; most agreed reverts and simplifications applied. |

## ✍️ How to add one

1. Copy the closest record to the next free number, `NNNN-short-slug.md`, and keep it to about
   25-65 lines, wrapped at about 100 columns.
2. Fill in Status and Date (the day the change landed, from `git log`), then Context, Decision,
   Alternatives considered, Consequences (good, and what was given up) and References (repo paths,
   commit hashes).
3. Write only what the repo or its history shows. If the reason was never recorded, write
   "Reason not recorded at the time" instead of guessing.
4. Never edit an accepted record's decision. Write a new one, set the old one's Status to
   `Superseded by [NNNN](NNNN-slug.md) (YYYY-MM-DD)`, and add the row here. The first backfill
   (0001-0017) folded later amendments into one record, marked with a dated note in Status (0011,
   0012); every new change gets a new record.
5. No private names: use `<tailnet>`, `<publicDomain>` and "the owner".
