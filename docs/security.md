# 🛡️ Security model

Administration apps have no internet route and no `home.arpa` name. You reach
them by their tailnet name, behind Keycloak. Only Jellyfin and Seerr are public,
on TCP 443. For the Host-header caveat, see
[Known limitations](#known-limitations).

This page draws on [`tailscale-policy.hujson`](tailscale-policy.hujson),
`route.lan` and `public` in [`chart/values.yaml`](../chart/values.yaml), the
templates named in each section, and the two host scripts.

<a id="access-matrix"></a>

## 🗺️ Access matrix

Each path type reaches the apps in a different way:

*   Tailnet: `https://<host>.<tailnet>`, through each app's Tailscale Service
    (`tcp:443`).
*   LAN: `http://<host>.home.arpa`, when `route.lan` is on.
*   Public: `https://<publicDomain>` and `https://seerr.<publicDomain>`, through
    the router's 443 forward.

| App | Public internet | Tailnet member | Tailnet administrator | LAN |
| --- | --- | --- | --- | --- |
| Jellyfin | Yes (`<publicDomain>`) | Yes (`svc:jellyfin`) | Yes | Yes (`jellyfin.home.arpa`) |
| Seerr | Yes (`seerr.<publicDomain>`) | Yes (`svc:seerr`) | Yes | Yes (`seerr.home.arpa`) |
| Homepage (`home`) | No | No | Keycloak sign-in | No |
| Radarr, Sonarr, Prowlarr, SABnzbd | No | No | Keycloak sign-in | No |
| Pi-hole web UI | No | No | Keycloak sign-in | No |
| Pi-hole DNS (53) | No | Yes (`pihole-dns`) | Yes | Yes |
| Dispatcharr | No | No | Keycloak sign-in | No |
| Grafana | No | No | Keycloak sign-in | No |
| Hubble UI | No | No | Keycloak sign-in | No |
| Keycloak (`auth`) | No | No | Yes (its own sign-in page) | No |
| ProtonVPN exit node | No | Yes | Yes | No |
| Server exit node | No | No | Yes | No |
| kubectl (Tailscale operator) | No | No | Yes, as `system:masters` | No |
| SSH, k3s API (22, 6443) | No | No | Yes (`tag:homelab`, break-glass) | Yes |

Tailnet members and LAN clients also reach Jellyfin and Seerr by their public
names. Tailnet members reach Jellyfin's public name over the subnet route.

On the LAN, ufw allows SSH and the k3s API, but you still need credentials.

"Keycloak sign-in" means two gates:

1.  The Tailscale grant, which covers administrators only.
2.  oauth2-proxy's `--allowed-group=admins` in the Keycloak homelab realm.

The only subnet-route access tailnet members have is `traefik-lan` on `tcp:443`
and `pihole-dns` on 53.

<a id="defense-layers"></a>

## 🧅 Defense layers

### Public routes

These layers are defined in `public.yaml` and `crowdsec.yaml`.

*   CrowdSec first: every public route runs the `crowdsec` bouncer middleware
    before anything else. Agents on each node read Traefik's JSON access log
    and Jellyfin's and Seerr's failed sign-ins. LAPI on the server keeps the ban
    list and the community blocklist. Bans last 4 h. CrowdSec never checks or
    bans the home LAN, pods, or the tailnet (`apps.crowdsec.trusted`).
*   Rate limits per client IP:
    *   `public-ratelimit`: average 100, burst 200. It sets no period, so
        Traefik's default of 1 s applies.
    *   `public-login-ratelimit`, on each app's `loginPath`: average 5 per
        1 min, burst 5. Jellyfin's login path is `/Users/AuthenticateByName`,
        and Seerr's is `/api/v1/auth/(jellyfin|local)`.
*   Security headers: `public-headers` sets HSTS `stsSeconds: 31536000` (one
    year, no `includeSubDomains` or preload), `X-Content-Type-Options: nosniff`,
    `Referrer-Policy: same-origin`, and `X-Frame-Options: SAMEORIGIN`.
    `public-headers-framed` (Jellyfin, `allowFraming: true`) drops
    X-Frame-Options, because the LG webOS app shows the server's page in its own
    iframe.
*   Certificates by DNS-01: Let's Encrypt issues them through the DNS host's
    API, so port 80 never opens to the internet. One certificate covers every
    public name.
*   Modern TLS only: the `default` TLSOption requires TLS 1.2 or later, allows
    only AEAD ciphers (AES-GCM and ChaCha20-Poly1305), and refuses names that
    have no certificate.
*   Access log: Traefik drops query strings, because Jellyfin clients put their
    `api_key` in stream URLs. Of the headers, it keeps only User-Agent.
*   A non-identifying name: `secrets.example.yaml` asks for a public name that
    doesn't identify the owner, since the name shows in public certificate
    logs.

### Administration apps

These layers are defined in `routes.yaml`, `sso.yaml`, and `keycloak.yaml`.

*   Tailnet only: administration apps set `route.lan: false`, so their route has
    no `<host>.home.arpa` match, only the `<host>.*.ts.net` pattern. The
    `home.arpa` path reaches Traefik straight from the LAN and skips the
    Tailscale policy, as the comment at the top of `routes.yaml` records. See
    the LAN-path limitation in [Known limitations](#known-limitations).
*   Keycloak forward auth: every app in `apps.keycloak.sso.protect` gets Traefik
    forward auth to one shared oauth2-proxy. It uses PKCE (S256), requires the
    `admins` group, sets a secure cookie for the tailnet domain, and keeps
    sessions in a localhost-only Redis. Sessions end after 30 min idle or 8 h in
    all, and oauth2-proxy rechecks them with Keycloak every 5 min. A sign-out,
    or a user turned off in Keycloak, takes effect within 5 min.
*   Keycloak realm: registration is off and brute-force protection is on.
    Keycloak itself is reachable only as `svc:auth`, which only administrators
    can reach.
*   Narrow header trust: Grafana and Dispatcharr trust the sign-in headers only
    from `network.serverPodCIDR`, which is Traefik's range. Grafana's
    NetworkPolicy admits only Traefik. Dispatcharr's (`media-apps`) also admits
    Homepage and the other media pods. The media pods run on the worker, outside
    that range. Homepage isn't pinned to a node (`node: null`), so when it runs
    on the server, it's inside that range.
*   Forwarded-header trust: Traefik's `web` entrypoint trusts `X-Forwarded-For`
    only from the server IP and `network.podGateway`.

### Cluster network

These layers are defined in `networkpolicies.yaml` and `cilium.yaml`.

*   Default-deny ingress: the `traefik`, `dashboard`, `media`, `auth`,
    `pihole`, `crowdsec`, `observability`, and `backup` namespaces deny all
    ingress, then allow each flow from a list mapped from live connection
    tracking. The policies are plain `networking.k8s.io/v1` objects that Cilium
    enforces. k3s's policy controller is off.
*   SABnzbd: it has no login of its own, so only Traefik, Homepage, Radarr,
    Sonarr, and Prowlarr may connect. Jellyfin and Seerr, the public apps, can't
    reach it.
*   Backup REST servers: they accept only pods in the `backup` namespace. Each
    repository is append-only. Backup jobs add snapshots, and only the
    maintenance job deletes.

### VPN leak protection

These layers are defined in `_helpers.tpl` and `proton-exit.yaml`.

*   SABnzbd, Prowlarr, and the ProtonVPN exit node run gluetun as a native
    sidecar. The pod's other containers share its network, so gluetun's
    firewall stops leaks: internet traffic leaves only through the tunnel, so
    it stops when the tunnel is down. Traffic to the LAN, pod, and Service
    ranges is still allowed.
*   The exit node runs Tailscale in userspace inside that network, so nothing
    leaks if the tunnel drops.

### Hosts

These layers are defined in `scripts/server.sh` and `scripts/worker.sh`.

*   kubectl through Tailscale identity: the operator's API proxy identifies
    callers by Tailscale and impersonates them, so no credential sits on disk.
    For break-glass access, SSH to the server and use its `~/.kube/config`
    (mode 600).
*   ufw on the server: the LAN and the router's WireGuard VPN (`10.5.5.0/24`)
    reach only ports 22, 6443, 53, and 80. The internet reaches 443/tcp and
    Tailscale's 41641/udp. Workers get 10250, 4240, and 4244. ufw allows
    Tailscale traffic on `tailscale0`.
*   firewalld on the worker: the pod and Service CIDRs and the server IP are in
    the trusted zone. Cockpit is turned off and closed in firewalld, because its
    password login on :9090 would be the only one on the LAN. mDNS, Bluetooth,
    and ModemManager are off.
*   Key-only SSH: the worker enforces it (`PasswordAuthentication no`,
    `KbdInteractiveAuthentication no`, `PermitRootLogin no`) and refuses to run
    without an `authorized_keys`. The server sets `PermitRootLogin no` and
    `X11Forwarding no`. Its key-only login comes from the install-time Raspberry
    Pi Imager setting.
*   SSH algorithms: both scripts offer only the Ed25519 host key, and no SHA-1 or
    64-bit MACs. Key exchange keeps OpenSSH's defaults, which prefer
    post-quantum algorithms.
*   Updates: the worker applies security updates daily without reboots.
    Tailscale on the server updates itself.
*   Router: it forwards TCP 443 only. No port 80, no UPnP.

<a id="secret-handling"></a>

## 🤫 Secret handling

*   `secrets/secrets.yaml`: holds every supplied secret and is gitignored
    (`secrets/`, `/secrets.yaml`, `**/10-secret.yaml`, `CREDENTIALS.txt`). You
    pass it to Helm with `-f`.
*   `secrets.example.yaml`: the committed template. It lists every key, with
    optional ones commented out, and has `CHANGE_ME` in place of every secret.
*   `chart/ci/example-values.yaml`: has placeholder values only, so the chart
    renders and lints without real secrets.
*   Generated, then kept: Helm makes these on first install and reads them back
    with `lookup` on every upgrade:
    *   Keycloak's database and bootstrap passwords
    *   OIDC client secrets
    *   oauth2-proxy's cookie secret
    *   The CrowdSec bouncer key
    *   Grafana's secrets
    *   The backup REST users
    *   Homepage's CrowdSec password

    None of them live in the repository or `secrets.yaml`. Keycloak's Secrets
    also carry `helm.sh/resource-policy: keep`. Preview changes with
    `--dry-run=server` so that `lookup` works.
*   Encrypted in the datastore: k3s encrypts Secrets with `secretbox`. A new
    cluster starts that way. An older one needs the one-time migration in
    [Secrets encryption](host-config.md#secrets-encryption).
*   Redacted snapshots: in [`app-config/`](app-config/README.md), `REDACTED`
    replaces API keys, passwords, hashes, tokens, notification keys, emails, and
    Jellyfin's server ID. `<tailnet>` and `<publicDomain>` replace the tailnet
    and public names.
*   Power-alert token: the worker's power-alert Telegram token lives in
    `/etc/power-alert.conf`, mode 600, outside git.

<a id="known-limitations"></a>

## ⚠️ Known limitations

*   Egress is open: policies cover ingress only. Any pod can reach the internet
    and any other pod that admits it.
*   Some namespaces have no policy: `kube-system`, `tailscale`, and `vpn-exit`.
*   No Pod Security Standards: namespaces carry no `pod-security.kubernetes.io`
    labels, and only some pods set a `securityContext`. Backup pods mount host
    paths, including `/var/lib/rancher/k3s/server` (the cluster's datastore,
    token, and TLS). The nightly jobs mount it read-only. The restore toolboxes,
    scaled to 0 until a restore, mount it read-write.
*   Disks aren't encrypted: the k3s encryption key sits on the server's SD card,
    next to the datastore. It protects a copied datastore file. It doesn't
    protect a stolen card, or stop anyone with root.
*   One restic password: it encrypts every repository, and the worker's pods
    hold it. Whoever controls the worker can read the server's backup there,
    which holds the cluster's secrets.
*   Backups are on-site only: both repositories are in the house. An off-site
    copy is still to do.
*   Some images float on `:latest`: Radarr, Sonarr, Prowlarr, and SABnzbd
    (linuxserver), and Homepage. Pi-hole and unbound use `:latest` but are
    pinned by digest. Jellyfin and the arr apps' gluetun are pinned. The
    images that float were left as they are.
*   Single control plane on an SD card: the Pi is the only k3s server and boots
    from its SD card. If it's down, so are Traefik, the k3s API, Pi-hole,
    CrowdSec, and the subnet router.
*   Every tailnet administrator is a cluster administrator: they get
    `system:masters` through the operator, and SSH and 6443 to `tag:homelab`.
    Grafana gives every signed-in user the `Admin` role.
*   CrowdSec fails open (`updateMaxFailure: -1`): if LAPI is down, Traefik keeps
    the last ban list. If Traefik can't download the bouncer plugin from GitHub
    at start, the public names return 404 until Traefik restarts. The reason
    for choosing fail-open wasn't recorded.
*   No Content-Security-Policy on the public names, because it breaks the LG
    Jellyfin app. Jellyfin also has no X-Frame-Options.
*   Apps with no login of their own: SABnzbd and Pi-hole have none, and Radarr,
    Sonarr, and Prowlarr use External authentication. Keycloak forward auth
    plus NetworkPolicy is the only gate.
*   The LAN path is dropped by host name, not by source. This comes from the
    templates and isn't tested live:
    *   Traefik's `web` entrypoint is open to the LAN on port 80.
    *   Administration routes match any `<host>.<anything>.ts.net` Host header.
    *   So a LAN client that sends that header reaches the administration
        routes over plain HTTP.

    Keycloak forward auth still applies to those routes, and the session cookie
    is `Secure`, so the browser never sends it over HTTP. Keycloak's own
    sign-in page has no forward auth.
*   Trusted ranges are wide: ufw treats the router's WireGuard VPN like the LAN,
    and CrowdSec never checks the whole LAN, pod range, or tailnet.
*   Manual steps:
    *   Delete Keycloak's `bootstrap-admin` by hand after the first sign-in.
    *   Recheck `network.podGateway` after a server reboot, or Traefik stops
        trusting `tailscale serve`'s client IPs.
