# 🛡️ Security model

Admin apps have no internet route and no home.arpa name (they are reached by their tailnet name,
behind Keycloak); only Jellyfin and Seerr are public, on TCP 443. See Known limitations for the
Host-header caveat.

Sources: [`tailscale-policy.hujson`](tailscale-policy.hujson), `route.lan` and `public` in
[`chart/values.yaml`](../chart/values.yaml), the templates named below, and the two host scripts.

## 🗺️ Access matrix

Tailnet paths are `https://<host>.<tailnet>` through each app's Tailscale Service (`tcp:443`). LAN
paths are `http://<host>.home.arpa` (`route.lan` on). Public paths are `https://<publicDomain>` and
`https://seerr.<publicDomain>`, through the router's 443 forward.

| App | Public internet | Tailnet member | Tailnet admin | LAN |
|---|---|---|---|---|
| Jellyfin | Yes (`<publicDomain>`) | Yes (`svc:jellyfin`, and the public name over the subnet route) | Yes | Yes (`jellyfin.home.arpa`, and the public name) |
| Seerr | Yes (`seerr.<publicDomain>`) | Yes (`svc:seerr`, and the public name) | Yes | Yes (`seerr.home.arpa`, and the public name) |
| Homepage (`home`) | No | No | Keycloak sign-in | No |
| Radarr, Sonarr, Prowlarr, SABnzbd | No | No | Keycloak sign-in | No |
| Pi-hole web UI | No | No | Keycloak sign-in | No |
| Pi-hole DNS (53) | No | Yes (`pihole-dns`) | Yes | Yes |
| Dispatcharr | No | No | Keycloak sign-in | No |
| Grafana | No | No | Keycloak sign-in | No |
| Hubble UI | No | No | Keycloak sign-in | No |
| Keycloak (`auth`) | No | No | Yes (its own login) | No |
| ProtonVPN exit node | No | Yes | Yes | No |
| Server exit node | No | No | Yes | No |
| kubectl (Tailscale operator) | No | No | Yes, as `system:masters` | No |
| SSH, k3s API (22, 6443) | No | No | Yes (`tag:homelab`, break-glass) | Yes (ufw allows the LAN; credentials still needed) |

"Keycloak sign-in" means two gates: the Tailscale grant (admins only) and oauth2-proxy's
`--allowed-group=admins` in the Keycloak homelab realm. Tailnet members' only subnet-route
access is `traefik-lan` on `tcp:443` and `pihole-dns` on 53.

## 🧅 Defence layers

### 🌐 Public routes (`public.yaml`, `crowdsec.yaml`)

- 🚫 **CrowdSec first.** Every public route runs the `crowdsec` bouncer middleware before anything
  else. Agents on each node read Traefik's JSON access log and Jellyfin's and Seerr's failed
  sign-ins; LAPI on the server keeps the ban list and the community blocklist. Bans last 4 h.
  The home LAN, pods and the tailnet (`apps.crowdsec.trusted`) are never checked or banned.
- ⏱️ **Rate limits per client IP.** `public-ratelimit`: average 100, burst 200 (no period set, so
  Traefik's 1 s default). `public-login-ratelimit` on each app's `loginPath`: average 5 per 1 min,
  burst 5. Jellyfin's login path is `/Users/AuthenticateByName`, Seerr's `/api/v1/auth/(jellyfin|local)`.
- 📋 **Security headers.** `public-headers`: HSTS `stsSeconds: 31536000` (one year, no
  `includeSubDomains` or preload), `X-Content-Type-Options: nosniff`, `Referrer-Policy: same-origin`,
  `X-Frame-Options: SAMEORIGIN`. `public-headers-framed` (Jellyfin, `allowFraming: true`) drops
  X-Frame-Options, because the LG webOS app shows the server's page in its own iframe.
- 🔏 **Certificates by DNS-01.** Let's Encrypt through the DNS host's API, so port 80 never opens
  to the internet. One certificate covers every public name.
- 🧾 **Access log.** Query strings are dropped (Jellyfin clients put their `api_key` in stream
  URLs); only User-Agent is kept among headers.
- 🪪 **A non-identifying name.** `secrets.example.yaml` asks for a public name that doesn't identify
  the owner, since it shows in public certificate logs.

### 🔐 Admin apps (`routes.yaml`, `sso.yaml`, `keycloak.yaml`)

- 🚪 **Tailnet only.** Admin apps set `route.lan: false`, so their route has no `<host>.home.arpa`
  match, only the `<host>.*.ts.net` pattern (see the LAN-path limitation below). The commit that
  added the flag (`9b2d4d7`) records why: the home.arpa path reaches Traefik straight from the LAN
  and skips the Tailscale policy.
- 🔑 **Keycloak forward auth.** Every app in `apps.keycloak.sso.protect` gets Traefik forward-auth
  to one shared oauth2-proxy: PKCE (S256), `admins` group required, secure cookie for the tailnet
  domain, sessions in a localhost-only Redis. Sessions end after 30 min idle or 8 h, and are
  rechecked with Keycloak every 5 min, so a sign-out or disabled user applies within 5 min.
- 🧱 **Keycloak realm.** Registration off, brute-force protection on. Keycloak itself is reachable
  only as `svc:auth` (admins).
- 🪝 **Header trust is narrow.** Grafana and Dispatcharr trust the sign-in headers only from
  `network.serverPodCIDR` (Traefik's range). Grafana's NetworkPolicy admits only Traefik;
  Dispatcharr's (`media-apps`) also admits Homepage and the other media pods. The media pods run
  on the worker, outside that range, but Homepage is not pinned (`node: null`) and, when it runs
  on the server, is inside it.
  Traefik's `web` entrypoint trusts `X-Forwarded-For` only from the server IP and
  `network.podGateway`.

### 🕸️ Cluster network (`networkpolicies.yaml`, `cilium.yaml`)

- 🚧 **Default-deny ingress** in `traefik`, `dashboard`, `media`, `auth`, `pihole`, `crowdsec`,
  `observability` and `backup`, then allow lists per flow (mapped from live connection tracking).
  Plain `networking.k8s.io/v1` objects, enforced by Cilium; k3s's policy controller is off.
- 📦 **SABnzbd** has no login of its own, so only Traefik, Homepage, Radarr, Sonarr and Prowlarr
  may connect; Jellyfin and Seerr, the public apps, cannot reach it.
- 💾 **Backup REST servers** accept only pods in the `backup` namespace. Each repository is
  append-only: backup jobs add snapshots, only the maintenance job deletes.

### 🕳️ VPN kill switches (`_helpers.tpl`, `proton-exit.yaml`)

- 🧯 SABnzbd, Prowlarr and the ProtonVPN exit node run gluetun as a native sidecar. The pod's other
  containers share its network, so its firewall is the kill switch. The exit node runs Tailscale in
  userspace inside that network, so nothing leaks if the tunnel drops.

### 🖥️ Hosts (`scripts/server.sh`, `scripts/worker.sh`)

- 🧑‍💻 **kubectl via Tailscale identity.** The operator's API proxy identifies callers by Tailscale and
  impersonates them; no credential on disk. Break-glass: SSH to the server and its `~/.kube/config`
  (mode 600).
- 🔥 **ufw on the server.** LAN and the router's WireGuard VPN (`10.5.5.0/24`) reach only 22, 6443,
  53 and 80. The internet reaches 443/tcp and Tailscale's 41641/udp. Workers get 10250, 4240 and
  4244. Tailscale traffic is allowed on `tailscale0`.
- 🔥 **firewalld on the worker.** The pod and Service CIDRs and the server IP are in the trusted
  zone. Cockpit is disabled and closed in firewalld (its password login on :9090 would be the only
  one on the LAN); mDNS, Bluetooth and ModemManager are off.
- 🗝️ **Key-only SSH.** The worker enforces it (`PasswordAuthentication no`,
  `KbdInteractiveAuthentication no`, `PermitRootLogin no`) and refuses to run without an
  `authorized_keys`. The server sets `PermitRootLogin no` and `X11Forwarding no`; its key-only login
  comes from the install-time Imager setting ([`pi-ubuntu-move.md`](pi-ubuntu-move.md) step P1).
- 🔄 **Updates.** The worker applies security updates daily without reboots; Tailscale on the
  server auto-updates.
- 🔌 **Router.** Forwards TCP 443 only. No port 80, no UPnP.

## 🤫 Secret handling

- 📁 **`secrets/secrets.yaml`** holds every supplied secret and is gitignored (`secrets/`,
  `/secrets.yaml`, `**/10-secret.yaml`, `CREDENTIALS.txt`). It is passed to Helm with `-f`.
- 📝 **`secrets.example.yaml`** is the committed template: every key (optional ones commented
  out), with `CHANGE_ME` in place of every secret.
- 🧪 **`chart/ci/example-values.yaml`** has placeholder values only, so the chart renders and lints
  without real secrets.
- ♻️ **Generated, then kept.** Keycloak's database and bootstrap passwords, OIDC client secrets,
  oauth2-proxy's cookie secret, the CrowdSec bouncer key, Grafana's secrets, the backup REST users
  and Homepage's CrowdSec password are made by Helm on first install and read back with `lookup` on
  every upgrade. None live in the repo or `secrets.yaml`. Keycloak's Secrets also carry
  `helm.sh/resource-policy: keep`. Preview with `--dry-run=server` so `lookup` works.
- ✂️ **Redacted snapshots.** [`app-config/`](app-config/README.md) has API keys, passwords, hashes,
  tokens, notification keys, emails and Jellyfin's server ID replaced by `REDACTED`, and the tailnet
  and public names by `<tailnet>` and `<publicDomain>`.
- 🔒 The worker's power-alert Telegram token lives in `/etc/power-alert.conf`, mode 600, outside git.

## ⚠️ Known limitations

- 📤 **Egress is open.** Policies cover ingress only; any pod can reach the internet and other pods
  that admit it.
- 🕳️ **Some namespaces have no policy:** `kube-system`, `tailscale` and `vpn-exit`.
- 🧷 **No Pod Security Standards.** Namespaces carry no `pod-security.kubernetes.io` labels, and
  only some pods set a `securityContext`. Backup pods mount host paths, including
  `/var/lib/rancher/k3s/server` (the cluster's datastore, token and TLS): read-only in the nightly
  jobs, read-write in the restore toolboxes (scaled to 0 until a restore).
- 🔑 **One restic password** encrypts every repository, and the worker's pods hold it, so whoever
  controls the worker can read the server's backup there, which holds the cluster's secrets.
- 🏠 **Backups are on-site only.** Both repositories are in the house; an off-site copy is still to do.
- 🏷️ **Some images float on `:latest`:** Radarr, Sonarr, Prowlarr, SABnzbd (linuxserver) and
  Homepage. Pi-hole and unbound use `:latest` but are pinned by digest. Reason not recorded at the
  time; the settings audit's reviewers disagreed (`image-latest`), only Jellyfin and the arr apps'
  gluetun were pinned, and these were left as they are.
- 💽 **Single control plane on an SD card.** The Pi is the only k3s server and boots from its SD
  card; if it is down, so are Traefik, the k3s API, Pi-hole, CrowdSec and the subnet router.
- 👑 **Every tailnet admin is cluster-admin** (`system:masters` through the operator) and has SSH and
  6443 to `tag:homelab`. Grafana gives every signed-in user the Admin role.
- 🔓 **CrowdSec fails open** (`updateMaxFailure: -1`): if LAPI is down, Traefik keeps the last ban
  list. If the bouncer plugin can't be downloaded from GitHub at start, the public names return 404
  until Traefik restarts. Reason for fail-open not recorded at the time.
- 🧩 **No Content-Security-Policy** on the public names (it breaks the LG Jellyfin app), and no
  X-Frame-Options on Jellyfin.
- 🧍 **Apps with no login of their own:** SABnzbd and Pi-hole have none, and Radarr, Sonarr and
  Prowlarr use External authentication. Keycloak forward auth plus NetworkPolicy is the only gate.
- 🏷️ **The LAN path is dropped by host name, not by source.** From the templates (not tested live):
  Traefik's `web` entrypoint is open to the LAN on port 80, and admin routes match any
  `<host>.<anything>.ts.net` Host header, so a LAN client that sends that header reaches the admin
  routes over plain HTTP. Keycloak forward auth still applies to them (and the session cookie is
  `Secure`, so it is never sent over HTTP), but Keycloak's own login page has no forward auth.
- 🌍 **Trusted ranges are wide.** The router's WireGuard VPN is treated like the LAN by ufw, and
  CrowdSec never checks the whole LAN, pod range or tailnet.
- 🧹 **Manual steps.** Keycloak's `bootstrap-admin` must be deleted by hand after the first sign-in.
  `network.podGateway` must be rechecked after a server reboot, or Traefik stops trusting
  `tailscale serve`'s client IPs.
