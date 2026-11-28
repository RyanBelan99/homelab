# 🏠 homelab

A two-node [k3s](https://k3s.io) cluster run entirely as code: a Raspberry Pi 4 on Ubuntu and a
MacBook Pro M1 Pro on Fedora Asahi, one Helm chart, Cilium networking, Tailscale-only admin
access, and a single public port (443) guarded by CrowdSec.

![k3s](https://img.shields.io/badge/k3s-v1.36.2-ffc61c?logo=k3s&logoColor=black)
![Cilium](https://img.shields.io/badge/Cilium-1.20.4-f8c517?logo=cilium&logoColor=black)
![Helm](https://img.shields.io/badge/Helm-4-0f1689?logo=helm&logoColor=white)
![Tailscale](https://img.shields.io/badge/Tailscale-Services-242424?logo=tailscale&logoColor=white)
![Ubuntu](https://img.shields.io/badge/Ubuntu-26.04-e95420?logo=ubuntu&logoColor=white)
![Fedora Asahi](https://img.shields.io/badge/Fedora-Asahi-51a2da?logo=fedora&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-green)

**[Services](#-services)** · **[Architecture](#-architecture)** · **[Decisions](#-key-decisions)** ·
**[Security](#-security-model)** · **[Setup](#-setup-walkthrough)** · **[Operations](#-operations)** ·
**[Lessons](#-lessons-learned)**

## 🎯 Principles

- **One source of truth.** Every service is a template in one Helm chart, driven by one values
  file and one gitignored secrets file. Nodes, IPs, paths, images and routes change in one place.
- **Nothing exposed but what must be.** Admin apps live only on the tailnet. The router forwards
  one port, TCP 443, for the two public media names, behind CrowdSec and rate limits.
- **One sign-in.** Every admin app sits behind Keycloak through one shared oauth2-proxy, including
  apps with no login of their own.
- **Every setting earns its place.** All 313 non-default settings were audited by two independent
  reviewers ([report](docs/settings-audit-2026-11-25.md)); most of the redundant ones were removed.
- **Changes are rehearsed, verified and reversible.** Migrations run from written runbooks with abort
  checks and a rollback ([Ubuntu move](docs/pi-ubuntu-move.md), [Cilium cutover](docs/cilium-cutover.md)),
  and backups are append-only with restore steps per app.

## 📊 At a glance

| | |
|---|---|
| Nodes | 2 (arm64): server and worker |
| Kubernetes objects from one chart | 186, including 18 Deployments, 7 CronJobs, 19 NetworkPolicies, 15 IngressRoutes |
| Tailscale Services | 12, one per app, granted per role |
| Open router ports | 1 (TCP 443) |
| Alert rules | 11, sent to Telegram with the measured value |
| Backup copies | 2 append-only restic repositories, nightly, both nodes |
| Settings audited | 313, each by two reviewers |

## 🖥️ Hardware

| Role | Machine | OS | Runs |
|---|---|---|---|
| Server | Raspberry Pi 4, 4 GB, SD card + USB backup stick | Ubuntu Server 26.04 LTS | k3s control plane, the front door (Traefik, Pi-hole, CrowdSec, Tailscale subnet router and exit nodes) |
| Worker | MacBook Pro M1 Pro, 10 cores, 16 GB, NVMe | Fedora Asahi Server (16 KiB pages) | Media, identity, observability; laptop kept on AC with an 80% charge limit and power-loss alerts |
| Network | Home router, wired LAN | | Forwards TCP 443 to the server; nothing else |

## 🧩 Services

**What people use**

| App | Purpose | Access | Runs on |
|---|---|---|---|
| Jellyfin 12.4 | Media server with live TV | Public, tailnet members, LAN | Worker |
| Seerr 3.5 | Request movies and shows | Public, tailnet members, LAN | Worker |
| Dispatcharr 0.34 | Free live TV channels (Pluto TV, Samsung TV Plus) for Jellyfin, with failover streams | Admins | Worker |
| Homepage | Dashboard with live pod status and app widgets | Admins | Any node |
| proton-exit | Tailscale exit node that leaves through ProtonVPN | Tailnet members | Server |

**The platform underneath**

| Layer | Tool | Runs on | Why it's here |
|---|---|---|---|
| Kubernetes | k3s v1.36.2 | Both | Single binary that fits a 4 GB Pi; its helm-controller installs the pinned charts below |
| Network | Cilium 1.20.4 + Hubble | Both (UI on worker) | eBPF NetworkPolicy and flow visibility; native routing, no tunnel ([ADR 0005](docs/adr/0005-cilium.md)) |
| Ingress | Traefik (chart 41.7.1) | Server | Hostname routing, forward auth, rate limits, Let's Encrypt over DNS-01 |
| DNS | Pi-hole + unbound | Server | Ad blocking for LAN and tailnet; upstream only over DNS-over-TLS ([ADR 0011](docs/adr/0011-pihole-unbound-dot.md)) |
| Remote access | Tailscale Services, subnet router, operator | Server | Per-app access by role, no open admin ports; kubectl by Tailscale identity ([ADR 0002](docs/adr/0002-tailscale-admin-access.md)) |
| Identity | Keycloak 26.8 + oauth2-proxy 7.15 | Worker | One sign-in and session policy for every admin app ([ADR 0009](docs/adr/0009-keycloak-shared-oauth2-proxy.md)) |
| Intrusion prevention | CrowdSec (chart 0.24.3) | Both | Bans abusive IPs on the public names, with a Telegram message per ban ([ADR 0010](docs/adr/0010-crowdsec-public-only.md)) |
| Observability | Prometheus 3.15, Grafana 13.3, kube-state-metrics, node-exporter | Worker (exporter on both) | Dashboards and 11 alert rules (disk, temperature, battery, certificates, backups, crash loops) |
| Backups | restic 0.19 + rest-server 0.14 | Both | Nightly, encrypted, append-only, two copies ([ADR 0008](docs/adr/0008-restic-append-only.md)) |
| Media automation | Radarr, Sonarr, Prowlarr, SABnzbd | Worker | Usenet downloads and indexers, each behind its own VPN kill switch ([ADR 0007](docs/adr/0007-usenet-behind-vpn.md)) |
| Public name | ddns-updater + a free dynamic-DNS name | Server | Keeps the name on the home IP ([ADR 0003](docs/adr/0003-letsencrypt-dns01.md)) |

## 🗺️ Architecture

**How traffic gets in.** Public clients reach two names through the router; everyone else comes in
over the tailnet, where each app is its own Tailscale Service.

```mermaid
flowchart LR
  subgraph Internet
    pub[Public clients]
    vpn[ProtonVPN]
    tg[Telegram]
  end
  subgraph Tailnet
    admin[Admin devices]
    member[Member devices]
  end
  router[Home router<br/>TCP 443 only]
  lan[LAN clients]
  subgraph Server[Server: Raspberry Pi 4]
    tss[tailscale serve<br/>subnet router]
    traefik[Traefik]
    crowdsec[CrowdSec]
    pihole[Pi-hole + unbound]
    exit[proton-exit]
  end
  subgraph Worker[Worker: MacBook M1 Pro]
    media[Jellyfin, Seerr]
    sso[oauth2-proxy + Keycloak]
    apps[Admin apps:<br/>arrs, Grafana, Hubble]
    dl[SABnzbd + Prowlarr<br/>behind gluetun]
    obs[Prometheus + Grafana]
  end
  home[Homepage<br/>either node]
  pub -->|HTTPS 443| router --> traefik
  traefik -->|public names| crowdsec
  lan -->|DNS| pihole
  lan -->|home.arpa| traefik
  admin & member -->|Tailscale Services| tss --> traefik
  member -->|exit node| exit -.-> vpn
  traefik --> media
  traefik -->|forward auth| sso --> apps
  sso --> home
  dl -.->|kill switch| vpn
  obs -.-> tg
  crowdsec -.-> tg
```

**How an admin signs in.**

```mermaid
sequenceDiagram
  participant B as Browser (tailnet)
  participant T as Traefik
  participant P as oauth2-proxy
  participant K as Keycloak
  participant A as Admin app
  B->>T: open Grafana on the tailnet
  T->>P: forward auth
  P-->>B: no session: redirect to Keycloak
  B->>K: sign in (password + one-time code)
  K-->>B: back with an auth code
  B->>P: /oauth2/callback
  P-->>B: session cookie for the tailnet domain
  B->>T: retry
  T->>P: forward auth (ok)
  T->>A: request, with the user's name
```

**How backups run.**

```mermaid
flowchart LR
  pi[Server state:<br/>k3s datastore, app data]
  wk[Worker state:<br/>app data, Postgres dumps]
  usb[(USB stick repo<br/>on the server)]
  wrepo[(Repo on the worker)]
  pi -->|03:30 nightly| usb
  pi -->|03:30 nightly| wrepo
  wk -->|03:30 nightly| usb
  usb -. 05:30 retention + check .-> usb
  wrepo -. 05:30 retention + check .-> wrepo
```

Each node backs up to append-only repositories: a compromised backup job can add snapshots but
never delete them. Failed or stale backups alert on Telegram.

## ⚖️ Key decisions

Each one has a decision record with the context, the alternatives and what was given up. Full index:
[`docs/adr/`](docs/adr/README.md).

| Decision | Chosen over | Trade-off accepted |
|---|---|---|
| [One Helm chart](docs/adr/0001-one-helm-chart.md) | Raw manifests (a GitOps controller was never evaluated) | No continuous drift reconciliation; deploys are manual |
| [Tailscale for admin access](docs/adr/0002-tailscale-admin-access.md) | Tailscale Funnel for the public names | Each app's Service must be defined before `server.sh` advertises it |
| [Cilium](docs/adr/0005-cilium.md) | flannel + the k3s policy controller | Needed a BTF kernel, so the Pi moved to Ubuntu first |
| [Node IPAM](docs/adr/0006-node-ipam.md) | LB-IPAM (MetalLB was never evaluated) | The front door is tied to the server's IP |
| [Ubuntu on the Pi](docs/adr/0004-ubuntu-on-the-pi.md) | Raspberry Pi OS | An estimated hour of downtime and new first-boot traps |
| [Usenet behind VPN kill switches](docs/adr/0007-usenet-behind-vpn.md) | qBittorrent and torrents | Paid Usenet and VPN; Radarr and Sonarr on fixed Service IPs, since gluetun's DNS can't resolve cluster names |
| [Append-only restic, two copies](docs/adr/0008-restic-append-only.md) | The earlier host-script design | Both copies are in the house (off-site is future work) |
| [Keycloak + one oauth2-proxy](docs/adr/0009-keycloak-shared-oauth2-proxy.md) | Each app's own login | Every admin app depends on one proxy and Keycloak; a proxy pod restart signs everyone out |
| [CrowdSec on public names, fail-open](docs/adr/0010-crowdsec-public-only.md) | Fail-closed, bouncing every route | A CrowdSec outage lets traffic through rather than block home use |
| [Version pinning](docs/adr/0012-version-pinning.md) | Floating tags everywhere | Five images still float on `:latest` (the linuxserver apps and Homepage) |
| [A MacBook as the worker](docs/adr/0014-macbook-worker.md) | Keeping the heavy apps on the Pi's SD card | 16 KiB pages break some images; no Linux hardware transcoding |

## 🔐 Security model

Admin apps have no internet route and no home.arpa name: they are reachable as Tailscale Services,
granted to admins in the [tailnet policy](docs/tailscale-policy.hujson), and behind Keycloak (one
Host-header caveat is in [`docs/security.md`](docs/security.md)). Only
Jellyfin and Seerr are public, on TCP 443, behind the CrowdSec bouncer, security headers and
per-IP rate limits (100 requests a second on public routes, 5 a minute on sign-in paths). Each app namespace denies ingress by
default; the VPN'd apps have kill switches; secrets live in a gitignored file or are generated by the
chart. The full model, the access matrix and the known limitations: [`docs/security.md`](docs/security.md).

## 🚀 Setup walkthrough

**Prerequisites:** a Tailscale account, a free dynamic-DNS name (DuckDNS or deSEC), a ProtonVPN plan,
a Usenet provider and indexers, a Telegram bot; on the workstation `helm` 4, `kubectl` and `tailscale`.

1. **Tailscale.** Apply [`docs/tailscale-policy.hujson`](docs/tailscale-policy.hujson) and define each
   app's Service on the admin console's Services page (tcp:443).
   > [!WARNING]
   > Define a Service before anything advertises it. A Service advertised first stays unapproved
   > until `sudo tailscale serve clear svc:<name>` and a re-run.
2. **Server.** On the Pi (Ubuntu Server 26.04): `sudo scripts/server.sh`. Reboot and re-run if it
   ends with "reboot for the new kernel". Verify: `sudo k3s kubectl get nodes` (NotReady is expected
   until Cilium is installed in step 5).
3. **Worker.** `sudo SERVER=<server-ip> K3S_TOKEN=<token> scripts/worker.sh`, then re-run `server.sh`
   so the server's firewall opens to it.
4. **Secrets.** `cp secrets.example.yaml secrets/secrets.yaml` and fill it in (it is gitignored).
5. **Preview and deploy.**
   ```bash
   helm template homelab chart -f secrets/secrets.yaml -n homelab --dry-run=server | kubectl diff -f -
   helm upgrade --install homelab chart -f secrets/secrets.yaml -n homelab --create-namespace
   ```
   Verify: both nodes Ready, `kubectl get pods -A` all Running.
6. **Publish.** Re-run `server.sh` to publish one Tailscale Service per app route, then open
   `https://home.<tailnet>`.
7. **App settings** the chart doesn't manage are listed in
   [`docs/host-config.md`](docs/host-config.md#-app-settings-outside-the-chart).

> [!TIP]
> To read what the chart produces without any secrets:
> `helm template homelab chart -f chart/ci/example-values.yaml`.

## 🔧 Operations

| Task | Where |
|---|---|
| Change anything | Edit `chart/values.yaml`, preview with `kubectl diff`, `helm upgrade` |
| Back up and restore (per app, per node) | [`docs/backups.md`](docs/backups.md) |
| Rebuild the server | [`docs/pi-ubuntu-move.md`](docs/pi-ubuntu-move.md) |
| Network migration and rollback | [`docs/cilium-cutover.md`](docs/cilium-cutover.md) |
| Host setup, CrowdSec, Keycloak, alerts | [`docs/host-config.md`](docs/host-config.md) |
| Every doc, by purpose | [`docs/README.md`](docs/README.md) |

## 🗂️ Repository layout

```
chart/
  values.yaml          central config: network, nodes, paths, every app
  templates/           one file per app, plus shared routes, SSO, storage, policies
  files/               scripts mounted into pods
  ci/example-values.yaml  placeholder values to render the chart without secrets
scripts/
  server.sh            server bootstrap (Ubuntu), safe to re-run
  worker.sh            worker bootstrap (Fedora Asahi), safe to re-run
docs/
  adr/                 decision records
  security.md          security model and known limitations
  host-config.md       everything outside Kubernetes
  backups.md           what is backed up, and how to restore
  pi-ubuntu-move.md    server rebuild runbook
  cilium-cutover.md    network migration runbook and rollback
  settings-audit-2026-11-25.md  audit of every non-default setting
  app-config/          snapshots of app settings the chart doesn't manage
  tailscale-policy.hujson  tailnet access policy
secrets.example.yaml   template for secrets/secrets.yaml (gitignored)
```

## 📚 Lessons learned

- **Memory page size matters.** The worker's kernel uses 16 KiB pages, and images that bundle
  jemalloc built for 4 KiB pages crash on it (an all-in-one Redis). Fix: official images only, and a
  BPF feature probe before trusting Cilium there.
- **A new OS can break a container quietly.** On Ubuntu 26.04, AppArmor's restriction on unprivileged
  unconfined processes stopped processes in a container from signalling each other, so the CrowdSec
  agent hung in `rsync`. Fix: one sysctl, now in `server.sh`.
- **Big cookies break small servers.** Splitting the sign-in cookie across several cookies pushed
  headers past Pi-hole's and Node's limits (400 and 431). Fix: sessions in Redis and a session-only
  check for background requests.
- **Shared relays can't carry video.** Tailscale Funnel stalled long streams, so the public names
  moved to a router port forward behind CrowdSec.
- **Some TV apps frame the server's page.** The LG Jellyfin app loads it in an iframe, which
  `X-Frame-Options` blanked; the public Jellyfin route now allows framing.
- **Helm doesn't remove what it doesn't own.** Fields once set with `kubectl apply` stayed live after
  the chart dropped them; the settings audit found and removed them with JSON patches.
- **Comments can restart a network.** Anything inside a k3s HelmChart's `valuesContent`, comments
  included, re-runs the chart install, so Cilium's comments are left alone.
- **Order matters with Tailscale Services.** A Service advertised before it is defined in the policy
  stays unapproved.

## 🧭 Roadmap

- CI on pull requests: `helm lint`, render with the example values, kubeconform, shellcheck, secret scanning.
- Renovate for chart versions and image digests, then pin the images that still float.
- An off-site third backup copy with its own key.
- Egress NetworkPolicies and Pod Security Standards.
- An x86 mini PC (hardware transcoding, 4 KiB pages) and an owned domain.

## 🙏 Acknowledgements

Built on [k3s](https://k3s.io), [Cilium](https://cilium.io), [Traefik](https://traefik.io),
[Tailscale](https://tailscale.com), [CrowdSec](https://crowdsec.net), [linuxserver.io](https://linuxserver.io),
[gluetun](https://github.com/qdm12/gluetun), [TRaSH Guides](https://trash-guides.info) and the
[Home Operations](https://github.com/home-operations) community. Changes were planned and run with
Claude Code as the operator under my approval; the runbooks record who ran each step.

## 📜 License

[MIT](LICENSE)
