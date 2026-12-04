# 🏠 homelab

<!-- On upgrade, update k3s (scripts/server.sh) and Cilium (values.yaml). -->
![k3s](https://img.shields.io/badge/k3s-v1.36.2-ffc61c?logo=k3s&logoColor=black)
![Cilium](https://img.shields.io/badge/Cilium-1.20.4-f8c517?logo=cilium&logoColor=black)
![Ubuntu](https://img.shields.io/badge/Ubuntu-26.04-e95420?logo=ubuntu&logoColor=white)
![Fedora Asahi](https://img.shields.io/badge/Fedora-Asahi-51a2da?logo=fedora&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-green)

A two-node k3s cluster at home, run entirely as code: a Raspberry Pi 4 and a
MacBook Pro M1 Pro, both arm64, deployed from one Helm chart. It serves a media
library and live TV to the household. Cilium runs the pod network, and every
administration app is reachable only over a private Tailscale network, called a
tailnet. The router forwards one port, TCP 443, to Traefik, which checks the two
public routes with a CrowdSec bouncer.

The server's move to Ubuntu and the pod network's move to Cilium ran from
written runbooks with stop conditions and a rollback, and two AI reviewers
judged each of the 313 settings that differ from their defaults.

For every doc in the repository, grouped by purpose, see the [docs
index](docs/README.md).

<a id="what-runs-on-it"></a>

## 🧩 What runs on it

<a id="hardware"></a>

### Hardware

*   Server: a Raspberry Pi 4 with 4 GB of RAM, an SD card, and a USB backup
    stick, on Ubuntu Server 26.04 LTS. It runs the k3s control plane and the
    front door: Traefik, Pi-hole, CrowdSec, and the Tailscale subnet router and
    exit nodes.
*   Worker: a MacBook Pro M1 Pro with 16 GB of RAM and NVMe storage, on Fedora
    Asahi Server. It runs media, identity, and observability. It stays on AC
    power with the lid switch ignored, an 80% charge limit, and power-loss
    alerts.
*   Network: a home router and a wired local area network (LAN). The router
    forwards only TCP port 443, to the server.

<a id="apps"></a>

### Apps

| App         | Purpose                                      | Access                       | Node     |
| ----------- | -------------------------------------------- | ---------------------------- | -------- |
| Jellyfin    | Media server with live TV                    | Public, tailnet members, LAN | Worker   |
| Seerr       | Requests for movies and shows                | Public, tailnet members, LAN | Worker   |
| Dispatcharr | Free live TV channels for Jellyfin           | Administrators               | Worker   |
| Homepage    | Dashboard with pod status and app widgets    | Administrators               | Any node |
| proton-exit | Tailscale exit node that leaves by ProtonVPN | Tailnet members              | Server   |

Dispatcharr pulls channels from Pluto TV and Samsung TV Plus, with failover
streams.

<a id="platform"></a>

### Platform

The `chart/values.yaml` file and the `scripts/server.sh` script pin the chart
and k3s versions and most image versions. Five images still float on `:latest`,
as listed in [Known limitations](#known-limitations).

*   Kubernetes: k3s, a single binary that fits the 4 GB Pi. Its helm-controller
    installs the pinned charts, and the whole cluster is one Helm chart.
*   Pod network: Cilium with Hubble gives eBPF NetworkPolicy and flow
    visibility. It uses native routing and no tunnel. The Hubble UI runs on the
    worker.
*   Ingress: Traefik on the server handles hostname routing, forward auth, rate
    limits, and Let's Encrypt certificates over DNS-01.
*   DNS: Pi-hole and unbound on the server. They block ads for the LAN and the
    tailnet, and send upstream queries only over DNS-over-TLS.
*   Remote access: Tailscale Services, a subnet router, and the Tailscale
    operator on the server. The tailnet policy grants each app by role, and the
    `kubectl` command authenticates by Tailscale identity.
*   Identity: Keycloak and one shared oauth2-proxy on the worker give one
    sign-in to every administration app.
*   Intrusion prevention: CrowdSec on both nodes. It bans abusive IP addresses
    on the public names and sends a Telegram message for each ban.
*   Observability: Prometheus, Grafana, and kube-state-metrics on the worker,
    with node-exporter on both nodes. Eleven Grafana alert rules cover node and
    app health, disk, temperature, battery, certificates, backups, crash loops,
    cluster metrics, and the CrowdSec agents, and send to Telegram.
*   Backups: restic to append-only REST servers, nightly and encrypted, with two
    copies. For the schedule, see [Backups](#backups).
*   Media automation: Radarr, Sonarr, Prowlarr, and SABnzbd on the worker find
    and download media through Usenet indexers. SABnzbd and Prowlarr each run
    behind their own gluetun VPN sidecar, whose firewall blocks all traffic if
    the tunnel drops.
*   Public name: ddns-updater on the server keeps a free dynamic-DNS name on the
    home IP address.

<a id="architecture"></a>
<a id="how-traffic-gets-in"></a>

## 🗺️ Architecture

<a id="traffic"></a>

### How traffic gets in

Public clients reach Jellyfin and Seerr through the router on TCP port 443.
Traefik checks each public request with the CrowdSec bouncer before it passes
the request on. Everyone else comes in over the tailnet, where each app is its
own Tailscale Service. On the LAN, Pi-hole answers DNS and Traefik serves
`home.arpa` names. Administration apps sit behind forward auth to oauth2-proxy
and Keycloak.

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
  traefik -.->|bouncer check on public names| crowdsec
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

<a id="how-an-administrator-signs-in"></a>

### How an administrator signs in

Every administration app uses the same sign-in. oauth2-proxy completes each
sign-in at Homepage's address, and then returns the browser to the app.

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

<a id="how-backups-run"></a>

### How backups run

Each node backs up every night to append-only repositories. For what each
node backs up, retention, and alerts, see [Backups](#backups).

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

<a id="security-summary"></a>

## 🔐 Security summary

*   Administration apps have no internet route and no `home.arpa` name. They're
    reachable only as Tailscale Services granted to administrators, and they sit
    behind Keycloak.
*   Only Jellyfin and Seerr are public. They sit behind the CrowdSec bouncer,
    security headers, and per-IP rate limits. The limits are 100 requests a
    second on public routes and 5 a minute on sign-in paths.
*   Eight namespaces deny ingress by default: `traefik`, `dashboard`, `media`,
    `auth`, `pihole`, `crowdsec`, `observability`, and `backup`. The
    `kube-system`, `tailscale`, and `vpn-exit` namespaces have no policy.
*   Cluster secrets live in one gitignored file, and the chart generates the
    rest. The worker's power-alert Telegram token lives in a mode 600 file on
    the worker, outside git.

For the access matrix, the defense layers, and the known limitations, including
a Host-header caveat, see the [security model](docs/security.md).

<a id="backups"></a>

## 💾 Backups

Every night at 03:30, each node backs itself up with restic. The job first
copies live databases consistently (SQLite online backups and Postgres dumps),
and then sends one snapshot to each of the node's repositories:

*   The server backs up the k3s datastore, its local volumes, `/etc/rancher`,
    and app data in `/mnt/config` to two repositories: the USB stick in the
    server, and a repository on the worker that keeps the server's state off the
    server.
*   The worker backs up its app data in `/mnt/config` to the USB stick.

At 05:30, a maintenance job on each repository's node keeps 7 daily, 5 weekly,
and 12 monthly snapshots and runs `restic check`. Failed or stale backups send a
Telegram alert. The repositories are append-only, so a compromised backup job
can add snapshots but can't delete them. For what each node backs up and how to
restore it, see [Backups](docs/backups.md).

<a id="notable-tradeoffs"></a>

## ⚖️ Notable tradeoffs

*   One Helm chart, deployed by hand, instead of raw manifests applied folder by
    folder: one place to change any setting, with no copy-pasted shared pieces
    or scattered secrets. There's no GitOps controller, so nothing applies a
    merged change by itself, and drift shows only when someone runs `kubectl
    diff`.
*   Ubuntu on the Pi instead of Raspberry Pi OS: Cilium needs a kernel with BPF
    Type Format (BTF) data, and the Raspberry Pi OS kernel has none. The move
    cost an estimated hour of front-door downtime and new first-boot traps.
*   Cilium instead of flannel and the k3s policy controller: one component for
    NetworkPolicy, routing, and LoadBalancer IP addresses, and Hubble shows
    dropped flows. It needed the Ubuntu move first, and turning it off now
    removes the only pod network, so a rollback needs a planned runbook.
*   Cilium Node IPAM (IP address management) instead of LB-IPAM. LB-IPAM can't
    share one IP address between two `Local`-policy Services in different
    namespaces with different selectors, and Traefik and Pi-hole both need the
    server's LAN IP address. Node IPAM gives each LoadBalancer Service its
    node's IP address, with no pool to manage. This ties the front door to the
    server's IP address, with no floating virtual IP.
*   Usenet instead of torrents: seeding took about 2 Mbps of the upload that
    remote streams need, and torrents needed a forwarded-port hook and a
    Cloudflare solver for some indexers. Usenet removes all three, at the cost
    of a paid provider plan and indexer accounts.
*   A VPN sidecar per download app: SABnzbd and Prowlarr each run their own
    gluetun sidecar, whose firewall cuts the app off instead of leaking if the
    tunnel drops. The cost is a VPN plan and, because gluetun's DNS can't
    resolve cluster names, pinned Service ClusterIPs and `hostAliases` for
    Prowlarr to reach Radarr and Sonarr.
*   A MacBook as the worker, instead of keeping the heavy apps on the Pi's SD
    card. It brings NVMe storage and an M1 Pro CPU, but its kernel uses 16 KiB
    memory pages, so images that bundle jemalloc built for 4 KiB pages crash on
    it. Jellyfin has no hardware transcoding there.
*   Keycloak and one shared oauth2-proxy instead of each app's own login: one
    sign-in covers every administration app, including apps with no login of
    their own. Every one of them now depends on that proxy and on Keycloak, and
    a restart of the proxy pod signs everyone out.
*   CrowdSec fails open rather than closed. Failing closed would block every
    public request after a set number of missed syncs. If its local API is down,
    Traefik keeps serving with the last ban list, so an outage doesn't take the
    public names down, but new bans aren't enforced. If Traefik can't download
    the bouncer plugin from GitHub at start, though, the public names return 404
    until Traefik restarts.

<a id="set-up-the-cluster"></a>
<a id="-setup-walkthrough"></a>

## 🚀 Set up the cluster

These steps rebuild the cluster on this hardware. To adapt it to other hardware,
change the node and network settings in the `chart/values.yaml` file first.

To read what the chart produces without any secrets, render it with the example
values:

```shell
helm template homelab chart -f chart/ci/example-values.yaml
```

Before you start, you need the following:

*   A Tailscale account.
*   A free dynamic-DNS name from DuckDNS or deSEC.
*   A ProtonVPN plan.
*   A Usenet provider and indexer accounts.
*   A Telegram bot and the ID of the chat that receives alerts.
*   The server running Ubuntu Server 26.04 LTS and the worker running Fedora
    Asahi Server, both on the LAN with SSH access.
*   On your workstation: Helm 4, `kubectl`, and `tailscale`.

To build the cluster, follow these steps:

1.  In the Tailscale console, on the **Access controls** page, paste the
    [tailnet policy](docs/tailscale-policy.hujson).
1.  On the **Services** page of the Tailscale console, define each app's Service
    on `tcp:443`.

    **Note:** Each Service must be in the tailnet policy and on the **Services**
    page before anything advertises it. A Service advertised first stays
    unapproved until you run `sudo tailscale serve clear svc:SERVICE_NAME`
    and run the `server.sh` script again. Replace `SERVICE_NAME` with the
    app's host name, such as `home`.

1.  On the server, run the bootstrap script:

    ```shell
    sudo scripts/server.sh
    ```

    On the first run, the script prints a Tailscale sign-in URL. Open it to
    add the server to the tailnet. If the script ends with
    `reboot for the new kernel`, reboot the server and run the script again.

    To check the server, run `sudo k3s kubectl get nodes`. The node reports
    `NotReady` until the chart installs Cilium in step 11.

1.  On the server, print the k3s join token:

    ```shell
    sudo cat /var/lib/rancher/k3s/server/node-token
    ```

1.  On the worker, join the cluster:

    ```shell
    sudo SERVER=SERVER_IP K3S_TOKEN=TOKEN scripts/worker.sh
    ```

    Replace the following:

    *   `SERVER_IP`: the server's LAN IP address.
    *   `TOKEN`: the join token from step 4.

    On the first run, the script asks for the Telegram bot token and chat ID
    for power-loss alerts. When the worker joins, the script prints `joined`.

1.  On the server, run the `server.sh` script again, so that the server's
    firewall admits the worker.
1.  On your workstation, copy the server's kubeconfig and point it at the
    server. Until the chart installs the Tailscale operator, this is the only
    way to reach the cluster:

    ```shell
    scp SERVER_IP:.kube/config ~/.kube/homelab
    export KUBECONFIG=~/.kube/homelab
    kubectl config set-cluster default --server=https://SERVER_IP:6443
    ```

1.  On your workstation, create the secrets file from the template. The
    `secrets/` directory is gitignored.

    ```shell
    cp secrets.example.yaml secrets/secrets.yaml
    ```

1.  In the `secrets/secrets.yaml` file, replace each `CHANGE_ME` value with your
    own.
1.  Preview the changes against the cluster:

    ```shell
    helm template homelab chart -f secrets/secrets.yaml -n homelab \
        --dry-run=server | kubectl diff -f -
    ```

1.  Deploy the chart:

    ```shell
    helm upgrade --install homelab chart -f secrets/secrets.yaml \
        -n homelab --create-namespace
    ```

    The deploy has succeeded when both nodes are `Ready` and
    `kubectl get pods -A` shows every pod `Running`.

1.  On the server, run the `server.sh` script again. It publishes one Tailscale
    Service for each app route.
1.  On your workstation, switch `kubectl` to the tailnet, and then delete the
    copied kubeconfig:

    ```shell
    unset KUBECONFIG
    tailscale configure kubeconfig tailscale-operator
    kubectl auth whoami
    rm ~/.kube/homelab
    ```

    From now on, `kubectl` works through the Tailscale operator with your
    tailnet identity, and no cluster credential stays on disk.
1.  In a browser on an administrator's device, open `https://home.TAILNET`.
    Replace `TAILNET` with your tailnet's DNS name from the **DNS** page of the
    Tailscale console, such as `tail1234.ts.net`. Homepage opens after you sign
    in.
1.  Apply the app settings that the chart doesn't manage, as listed in [App
    settings outside the
    chart](docs/host-config.md#-app-settings-outside-the-chart).

<a id="change-and-operate"></a>

## 🔧 Change and operate the cluster

To change anything, edit the `chart/values.yaml` file, preview the change with
`kubectl diff` as in step 10, and then run `helm upgrade`.

Claude Code plans and runs changes to the cluster, and I review every plan
before it touches the live cluster. Migrations follow written runbooks with stop
conditions and a rollback, and the runbooks record who ran each step.

The read-only settings audit of November 25, 2026 listed all 313 settings that
differ from their defaults. Two independent AI reviewers judged each setting:
they agreed on 278 and disagreed on 35. I applied most agreed changes and acted
on 14 of the 35 disagreements, some in part.

For other tasks, use these docs:

*   To back up or restore an app or a node, see [Backups](docs/backups.md).
*   For host setup, CrowdSec, Keycloak, and alerts, see [host
    configuration](docs/host-config.md).

<a id="repository-layout"></a>

## 🗂️ Repository layout

Start with the `chart/values.yaml` file. It sets the nodes, network, paths,
images, and routes for every app.

```text
chart/
  values.yaml                     central config: network, nodes, paths, every app
  templates/                      one file per app, plus shared routes, SSO, storage, policies
  files/                          scripts mounted into pods
  ci/example-values.yaml          placeholder values to render the chart without secrets
scripts/
  server.sh                       server bootstrap (Ubuntu), safe to re-run
  worker.sh                       worker bootstrap (Fedora Asahi), safe to re-run
docs/
  README.md                       docs index, grouped by purpose
  app-config/                     snapshots of app settings the chart doesn't manage
  security.md                     security model and known limitations
  host-config.md                  everything outside Kubernetes
  backups.md                      what is backed up, and how to restore
  tailscale-policy.hujson         tailnet access policy
secrets.example.yaml              template for secrets/secrets.yaml (gitignored)
LICENSE                           MIT License
```

<a id="lessons-learned"></a>

## 📚 Lessons learned

*   A new OS can break a container quietly. On Ubuntu 26.04, AppArmor's
    restriction on unprivileged unconfined processes stopped processes in a
    container from signaling each other, so the CrowdSec agent hung. The
    `server.sh` script now sets one sysctl to fix it.
*   Big cookies break small servers. Splitting the sign-in cookie across several
    cookies made Homepage and Pi-hole reject requests with 431 and 400 errors.
    Sessions moved to Redis, so the browser holds a small cookie.
*   Shared relays can't carry video. Tailscale Funnel stalled long streams, so
    the public names moved to a router port forward behind CrowdSec.
*   Some TV apps frame the server's page. The LG Jellyfin app loads it in an
    iframe, which `X-Frame-Options` blanked, so the public Jellyfin route allows
    framing.
*   Helm doesn't remove what it doesn't own. Fields that an old `kubectl apply`
    set stay live after the chart drops them, and they can break `helm upgrade`.
    A JSON patch removes them.
*   Comments can restart a network. Any change inside a k3s HelmChart's
    `valuesContent`, comments included, runs the chart install again, so a
    comment edit restarts the Cilium agents. The Cilium HelmChart's comments
    stay as they are.

<a id="known-limitations"></a>

## ⚠️ Known limitations

*   Both backup copies are in the same house.
*   One restic password encrypts every repository, and the worker's pods hold
    it.
*   The server is the only control plane, and it boots from an SD card.
*   Pull requests run only the docs style check. The chart and scripts have no
    CI yet.
*   Five images float on `:latest`: Radarr, Sonarr, Prowlarr, SABnzbd, and
    Homepage.
*   NetworkPolicies cover ingress only, and namespaces have no Pod Security
    Standards labels.
*   A drained MacBook stays off until someone opens its lid.

For the full list, see the known limitations in the [security
model](docs/security.md).

<a id="next-steps"></a>

## 🧭 Next steps

*   Chart and script checks on pull requests: `helm lint`, a render with the
    example values, kubeconform, shellcheck, and secret scanning.
*   Renovate for chart versions and image digests, then pins for the images that
    still float.
*   An off-site third backup copy with its own key.
*   Egress NetworkPolicies and Pod Security Standards.
*   An x86 mini PC, for hardware transcoding and 4 KiB pages, and an owned
    domain.

<a id="acknowledgments"></a>

## 🙏 Acknowledgments

This cluster builds on [k3s](https://k3s.io), [Cilium](https://cilium.io),
[Traefik](https://traefik.io), [Tailscale](https://tailscale.com),
[CrowdSec](https://crowdsec.net), [linuxserver.io](https://linuxserver.io),
[gluetun](https://github.com/qdm12/gluetun), and [TRaSH
Guides](https://trash-guides.info).

<a id="status-and-contact"></a>

## 📬 Status and contact

Maintained by [Ryan Belan](https://github.com/RyanBelan99). To report a problem,
[open an issue](https://github.com/RyanBelan99/homelab/issues).

This is a personal homelab. It's in active use and built for this hardware. To
adapt it, change the node and network settings in the `chart/values.yaml` file
first.

The code is under the [MIT License](LICENSE).

<a id="see-also"></a>

## 🔗 See also

*   [Docs index](docs/README.md): every doc, grouped by purpose.
*   [App config snapshots](docs/app-config/README.md): redacted copies of app
    settings the chart doesn't manage.
*   [Example values](chart/ci/example-values.yaml): placeholder values for
    rendering the chart without secrets.
