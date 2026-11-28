# 🏠 homelab

A two-node [k3s](https://k3s.io) cluster run as code: one Helm chart, one config
file, one secrets file. Remote admin access is Tailscale only; the one open router port,
TCP 443, serves the public Jellyfin and Seerr names behind CrowdSec.

## 🧱 Stack

| Service | Role |
|---|---|
| Traefik | Front door: routes every app by hostname |
| Pi-hole + unbound | Network DNS and ad blocking, DNS-over-TLS upstream |
| Jellyfin | Media server, with free live TV via Dispatcharr |
| Seerr | Request page for movies and shows |
| Radarr, Sonarr, Prowlarr, SABnzbd | Media automation; Usenet downloads and indexers behind a VPN kill switch |
| Homepage | Dashboard with live pod status |
| proton-exit | Tailscale exit node that leaves through ProtonVPN |
| Tailscale operator | kubectl over the tailnet, authenticated by Tailscale identity |
| Cilium | Pod network and NetworkPolicy engine, Hubble flow UI |
| Keycloak + oauth2-proxy | One sign-in for the admin apps |
| CrowdSec | Bans attackers on the public names |
| Prometheus + Grafana | Metrics, dashboards, Telegram alerts |
| restic | Nightly encrypted backups of both nodes |

**Nodes:** a Raspberry Pi 4 (server, front door) and a MacBook Pro M1 Pro on
Fedora Asahi (worker, media and storage).

## 🗂️ Layout

```
chart/
  values.yaml      central config: network, nodes, paths, every app
  templates/       one file per app, plus shared routes, namespaces and secrets
  files/           scripts mounted into pods
secrets.example.yaml  template for secrets/secrets.yaml (gitignored)
scripts/
  server.sh        server bootstrap, safe to re-run
  worker.sh        worker bootstrap, safe to re-run
docs/
  host-config.md   everything outside Kubernetes
  backups.md       what is backed up, setup, restore
  cilium-cutover.md  flannel to Cilium runbook and rollback
  pi-ubuntu-move.md  rebuild the server on Ubuntu
  settings-audit-2026-11-25.md  audit of non-default settings
  app-config/      snapshots of app settings the chart doesn't manage
  tailscale-policy.hujson  tailnet access policy
```

## 🌐 Access

Each app gets `https://<host>.<tailnet>.ts.net` from its `route.host`, as its own Tailscale
Service. Apps with `route.lan` on (Jellyfin, Seerr) also get `<host>.<localDomain>` on the LAN
(Pi-hole points the domain at Traefik), and a public HTTPS name on `secrets.publicDomain`
([Public HTTPS](docs/host-config.md#-public-https)).

Access is granted per app in the tailnet policy: members get Jellyfin, Seerr,
DNS and the ProtonVPN exit node; admins get everything.

## 🚀 Deploy

```bash
cp secrets.example.yaml secrets/secrets.yaml   # fill in
helm upgrade --install homelab chart -f secrets/secrets.yaml -n homelab --create-namespace
```

Change a node, IP, path, image or schedule in `chart/values.yaml` and run the same command.

Preview a change before applying it (`--dry-run=server` lets the chart read the secrets it already
stored, so generated passwords don't show as changes):

```bash
helm template homelab chart -f secrets/secrets.yaml -n homelab --dry-run=server | kubectl diff -f -
```

`kubectl diff` can't show a removed container or volume (Helm sets no last-applied annotation);
`helm upgrade ... --dry-run=server` validates those.

## 🔧 Rebuild from scratch

1. Tailscale: apply [`docs/tailscale-policy.hujson`](docs/tailscale-policy.hujson).
2. Server: `sudo scripts/server.sh` (if it ends with "reboot for the new kernel", reboot and re-run).
   The node stays NotReady until the chart installs Cilium in step 4.
3. Worker: `sudo SERVER=<server-ip> K3S_TOKEN=<token> scripts/worker.sh`, then re-run `server.sh`.
4. Define each app's Service on the Tailscale admin console's Services page (tcp:443), deploy the
   chart, then re-run `server.sh` to publish them. A Service advertised before it is defined stays
   unapproved until `sudo tailscale serve clear svc:<name>` and a re-run.

Details: [`docs/host-config.md`](docs/host-config.md).

App state lives on the nodes in `paths.config` and `paths.data`, not in git: restore it from the
nightly backups ([`docs/backups.md`](docs/backups.md)).
