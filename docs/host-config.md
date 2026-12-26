# 🖥️ Host configuration

<!-- vale Google.WordListCase = NO -->

This page covers everything outside Kubernetes: the two host scripts, the
Tailscale admin console, public HTTPS, and the app settings that the chart
doesn't manage. It also collects operating notes for CrowdSec, observability,
Cilium, storage, Keycloak, and kubectl. "Admin console" is the name that both
Tailscale and Keycloak give their settings UI.

<!-- vale Google.WordListCase = YES -->

<a id="host-scripts"></a>

## 📜 Host scripts

Each machine has one script. Both scripts detect their network, hostname, and
administrator account, and both are safe to re-run. The worker's first run
also needs `SERVER` and `K3S_TOKEN`. Keep both scripts in the same folder:
`worker.sh` installs the k3s version that `server.sh` pins.

| Script | Machine | Does |
| --- | --- | --- |
| [`server.sh`](../scripts/server.sh) | Raspberry Pi 4 (Ubuntu Server 26.04) | Hardened SSH, host DNS pinned off Pi-hole, k3s server (flannel, ServiceLB and policy controller off for Cilium), `ufw`, Tailscale subnet router + exit node, one Tailscale Service per app route |
| [`worker.sh`](../scripts/worker.sh) | Minisforum MS-01 SE (Ubuntu Server 26.04) | Key-only SSH, daily security updates, app folders, media drive mount, `ufw`, k3s agent |

Re-run `server.sh` in these cases:

*   After a worker joins: the script opens the kubelet port (10250), the
    Cilium health port (4240), and the Hubble Relay port (4244) to it.
*   After you add an app: the script publishes the app's Tailscale Service.

<a id="worker-notes"></a>

## 💻 Worker notes

*   Two architectures: the worker is amd64 and the server is arm64. An image
    pinned to one platform's digest runs on only one of them.
*   Installing Ubuntu: the guided storage layout gives the system only part of
    the disk. On the storage screen, grow `ubuntu-lv` to the full size.
*   Power cuts: the worker has no battery. In the BIOS, set it to turn on when
    power returns.
*   No alert when the worker is down: Grafana runs on it, so a dead worker
    can't report itself.
*   Jellyfin's GPU comes from Intel's device plugin (`intel-gpu.yaml`). While
    the plugin finds no GPU, the Jellyfin pod stays `Pending`. To transcode on
    the CPU instead, set `apps.jellyfin.intelGpu` to `false`. To check the GPU,
    run this. It prints `1`:

    ```bash
    kubectl get node centralstation -o jsonpath='{.status.allocatable.gpu\.intel\.com/i915}'
    ```

*   Media drive: `/mnt/data` is the ext4 drive labeled `homelab-media`. The
    worker boots without it. The empty mount point is read-only, so downloads
    can't fill the system disk by mistake. After you plug the drive back in,
    run `worker.sh` again and restart the media apps.

<a id="format-the-media-drive"></a>

### Format the media drive

You do this once, before the first `worker.sh` run. It erases the drive.

1.  On the worker, find the drive by its stable name. Look for TRAN `usb`, its
    size and model, and nothing mounted:

    ```bash
    lsblk -o NAME,TRAN,SIZE,FSTYPE,LABEL,MODEL,MOUNTPOINTS
    ls -l /dev/disk/by-id/usb-*
    ```

1.  Set `DISK` to its `/dev/disk/by-id/usb-...` name, the one without
    `-part`. The command does nothing if any part of the disk is mounted, as
    the system disk always is:

    ```bash
    DISK=/dev/disk/by-id/usb-CHANGE_ME
    [ -b "$DISK" ] && [ -z "$(lsblk -nro MOUNTPOINTS "$DISK" | tr -d '[:space:]')" ] && sudo wipefs -a "$DISK" && echo ',,L' | sudo sfdisk --label gpt "$DISK" && sudo udevadm settle && sudo mkfs.ext4 -m 0 -L homelab-media "$DISK-part1"
    ```

<a id="secrets-encryption"></a>

## 🔐 Secrets encryption

k3s encrypts Secrets in its datastore with the `secretbox` provider. On a new
cluster, `server.sh` turns it on before the first start. On a cluster that
started without it, `server.sh` prints a warning and leaves it off, because the
setting alone encrypts only Secrets written later. To check it, run this on the
server:

```bash
sudo k3s secrets-encrypt status
```

To migrate an existing cluster, do this once:

1.  [Run a backup](backups.md#run-a-backup-now) of the server, and wait for it
    to complete. An interrupted key rotation can corrupt the datastore.
1.  On the server, create the encryption configuration:

    ```bash
    sudo k3s secrets-encrypt enable
    ```

1.  Add the setting to the k3s configuration, and restart k3s:

    ```bash
    printf 'secrets-encryption: true\nsecrets-encryption-provider: secretbox\n' | sudo tee -a /etc/rancher/k3s/config.yaml
    sudo systemctl restart k3s
    ```

1.  Check that the status shows `Current Rotation Stage: start` and
    `All hashes match`. If it doesn't, stop here.
1.  Create the key and re-encrypt every Secret:

    ```bash
    sudo k3s secrets-encrypt rotate-keys
    ```

1.  When the status shows `reencrypt_finished`, restart k3s again. The status
    is now `Enabled`, with an active `XSalsa20-POLY1305` key.
1.  A day later, run `rotate-keys` a second time. The datastore keeps each
    Secret's previous value next to the current one, so after one rotation the
    unencrypted value is still there.
1.  Another day later, restart k3s. By then k3s has dropped the old rows, and
    its startup cleanup removes them from the database file.

Backups from before the migration still hold the unencrypted datastore, but
restic encrypts them.

The key is in `/var/lib/rancher/k3s/server/cred/encryption-config.json`. The
nightly backup includes it. A datastore restored without that file has
unreadable Secrets, so always restore the whole `/var/lib/rancher/k3s` folder.

<a id="tailscale-admin-console"></a>

<!-- vale Google.WordListCase = NO -->

## 🔒 Tailscale admin console

<!-- vale Google.WordListCase = YES -->

*   Policy: [`tailscale-policy.hujson`](tailscale-policy.hujson).
*   DNS: set the nameserver to the server's LAN IP, and turn on Override DNS
    servers and Use with exit node. Turn on HTTPS Certificates.
*   Services: define each app route on the Services page (`tcp:443`).
*   Funnel: off. Jellyfin's public path is the router forward to Traefik (see
    [Public HTTPS](#public-https)). Funnel's shared relays stalled heavy
    streams.

Add a new Service to the policy and the Services page _before_
`tailscale serve` advertises it. A host that advertised too early stays
unapproved until you run `sudo tailscale serve clear svc:<name>` and then the
serve command again.

<a id="public-https"></a>

## 🌍 Public HTTPS

*   Name: `secrets.publicDomain` on DuckDNS (`public.provider`). ddns-updater
    keeps it on the home IP. Certificates come from Let's Encrypt by DNS-01, so
    port 80 stays closed.
*   Router: forward external TCP 443 to the server's LAN IP, port 443. No
    port 80, no UPnP.
*   At home, Pi-hole answers the name with the server's LAN IP. Tailnet devices
    reach it through the subnet route (the `traefik-lan` grant).

To move from the staging resolver to `le`, delete `/data/acme-le-staging.json`
in the Traefik pod and restart the pod. Otherwise Traefik keeps serving the
staging certificate.

<a id="crowdsec"></a>

## 🛡️ CrowdSec

<a id="how-crowdsec-works"></a>

### How CrowdSec works

*   Agents: one per node. They read Traefik's JSON access log and Jellyfin's
    and Seerr's failed sign-ins.
*   LAPI: runs on the server, keeps the ban list, and shares attacker IPs with
    CrowdSec's free community blocklist.
*   Bouncer: the `crowdsec` middleware runs first, on the public routes only.
    The home LAN, pods, and the tailnet (`apps.crowdsec.trusted`) are never
    checked or banned.
*   Fail-open (`updateMaxFailure: -1`): if LAPI is down, Traefik keeps
    enforcing the last ban list it pulled.
*   Plugin download: Traefik downloads the bouncer plugin from GitHub when it
    starts. If that fails, the public names return 404 until Traefik restarts.
    LAN and tailnet routes are unaffected.
*   Seerr parser: the hub's Jellyseerr parser doesn't know the "Failed sign-in
    attempt" message that Seerr v3 logs. `homelab/seerr-logs` in `crowdsec.yaml`
    covers it.

<a id="agent-registration-after-a-reboot"></a>

### Agent registration after a reboot

After a node reboot, an agent pod comes back with its old name and can't
re-register. Registration fails with "user already exist"
([helm-charts#252](https://github.com/crowdsecurity/helm-charts/issues/252)).
Every 5 minutes, the `crowdsec-agent-watchdog` CronJob deletes any agent whose
registration has failed 3 times, so the agent returns under a new name. LAPI
deletes registrations that go unused for 7 days.

To do it by hand:

```bash
kubectl -n crowdsec delete pod -l type=agent
```

<a id="agent-hang-on-ubuntu-2604"></a>

### Agent hang on Ubuntu 26.04

On Ubuntu 26.04, the agent's start script hangs forever in `rsync` unless
`kernel.apparmor_restrict_unprivileged_unconfined = 0`. `server.sh` sets it in
`/etc/sysctl.d/20-apparmor.conf`.

With Ubuntu's default of 1, containers run as
`cri-containerd.apparmor.d//&unconfined`, a stack that the containerd
profile's signal rules don't match. Processes in one container can't signal
each other (`apparmor="DENIED" operation="signal"` in `dmesg`), and rsync never
gets its end-of-run SIGUSR2.

Containers keep the label they started with. Check that
`cat /proc/<pid>/attr/current` shows `cri-containerd.apparmor.d (enforce)`, and
restart any pod that still shows `//&unconfined`.

<a id="homepage-widget-machine"></a>

### Homepage widget machine

Homepage's CrowdSec widget signs in as the machine `homepage`, with the
password that the chart keeps in `homepage-widgets`. The machine lives in
LAPI's database, so after a fresh CrowdSec install, register it again:

```bash
kubectl -n dashboard get secret homepage-widgets -o jsonpath='{.data.HOMEPAGE_VAR_CROWDSEC_PASSWORD}' | base64 -d | kubectl -n crowdsec exec -i deploy/crowdsec-lapi -- sh -c 'cscli machines add homepage --password "$(cat)" --force -f /dev/null'
```

<a id="ban-notifications"></a>

### Ban notifications

Each ban that CrowdSec decides itself sends a Telegram message with the IP,
country, network, and scenario. Bans within 30 seconds share one message.
Community blocklist entries don't send a message. The text is `telegram.yaml`
in `crowdsec.yaml`. To test it:

```bash
kubectl -n crowdsec exec deploy/crowdsec-lapi -- cscli notifications test telegram
```

<a id="useful-crowdsec-commands"></a>

### Useful CrowdSec commands

```bash
kubectl -n crowdsec exec deploy/crowdsec-lapi -- cscli decisions list
kubectl -n crowdsec exec deploy/crowdsec-lapi -- cscli alerts list
kubectl -n crowdsec exec deploy/crowdsec-lapi -- cscli decisions delete --ip <ip>
```

<a id="observability"></a>

## 📈 Observability

*   Grafana: `grafana.<tailnet>`, for the Keycloak `admins` group, with
    Keycloak sign-in and no second login. It has node, Traefik, and CrowdSec dashboards,
    pinned in `apps.observability.dashboards`.
*   Pods: one pod in the `observability` namespace runs Prometheus (15 days,
    4 GB cap), Grafana, and kube-state-metrics. A node-exporter runs on each
    node. Prometheus scrapes the node-exporters and the `metrics` ports of
    Traefik and CrowdSec.
*   Alerts: Grafana rules in `apps.observability.alerts`, sent to Telegram
    (`secrets.telegram`). Each rule's `summary` is its message line
    (`$values.A.Value` is the measured number). The Telegram layout around it
    is the contact point's `message` in `observability.yaml`.
*   Tailscale Service: add `svc:grafana` to the Services page before
    `server.sh` serves it.

Grafana shows provisioned rules read-only. Edit them in the values, then run
`helm upgrade` and
`kubectl -n observability rollout restart deploy/observability`.

<a id="cilium"></a>

## 🐝 Cilium

*   Running since 2026-11-25 ([`cilium.yaml`](../chart/templates/cilium.yaml)):
    Cilium is the pod network (native routing, no tunnel) and the
    NetworkPolicy engine. k3s's flannel, policy controller, and ServiceLB are
    off; kube-proxy stays. Node IPAM gives Traefik and Pi-hole 192.168.0.34.
*   Router IP: Traefik trusts `tailscale serve` traffic from the Pi's Cilium
    router IP (`network.podGateway`, 10.42.0.12). After a Pi reboot, check
    that it's unchanged:

    ```bash
    kubectl get ciliumnode centralpi -o jsonpath='{.spec.addresses[?(@.type=="CiliumInternalIP")].ip}'
    ```

*   Hubble UI: the Hubble tile on Home, or `https://hubble.<tailnet>`
    (Keycloak sign-in, Tailscale Service `svc:hubble`). Without the route, run
    `kubectl -n kube-system port-forward svc/hubble-ui 12000:80`, then open
    `http://localhost:12000`.
*   Dropped flows per node: run this against a Cilium pod. Expect IPv6 router
    solicitations, because the cluster is IPv4 only.

    ```bash
    kubectl -n kube-system exec <cilium pod> -c cilium-agent -- hubble observe --verdict DROPPED
    ```

<a id="storage-and-network-policies"></a>

## 🗄️ Storage and network policies

*   Node-bound volumes: app folders under `/mnt/config` and `/mnt/data` are
    node-bound volumes (`storage.volumes` in values, `storage.yaml`). Each is a
    local PersistentVolume pinned to the node that holds the folder, and
    pre-bound to one claim. Data stays in place. Add a folder there, not as a
    `hostPath`.
*   Moving an app to another node is explicit: scale it to 0, copy the
    folder, change its entry, and scale it up.
*   Network policies: each namespace with apps denies incoming traffic except
    the flows listed in `networkpolicies.yaml`. Egress stays open. SABnzbd
    accepts only Traefik, Homepage, Radarr, Sonarr, and Prowlarr. A new app
    that another app or Homepage calls needs its flow added there.

<a id="fix-fields-an-old-kubectl-apply-owns"></a>

### Fix fields an old kubectl apply owns

When `helm upgrade` fails with the error
`may not specify more than 1 volume type`, an old `kubectl apply` still owns
that volume. Replace it with a JSON patch
(`kubectl patch --type=json`: remove the old field and add the new one), then
upgrade again.

Helm 4 also leaves behind fields that such an old apply owns when the chart
drops them, such as a volume or an `envFrom`. If a pod then waits on something
that no longer exists (`secret "..." not found`), remove the stale field the
same way. Check `kubectl diff` after any upgrade that removes fields.

<a id="app-settings-outside-the-chart"></a>

## 🧰 App settings outside the chart

The apps keep these settings in their own config files (under `paths.config`),
not in Helm values. Re-apply them after you wipe an app's config.

<!-- The Setting column quotes each app's own UI labels. -->
<!-- vale Google.WordListCase = NO -->

| App | Setting | Value | Why |
| --- | --- | --- | --- |
| Jellyfin | Networking > Known proxies | `10.42.0.0/16`, `192.168.0.34` | Trust Traefik's and `tailscale serve`'s `X-Forwarded-For`, so Jellyfin sees the real client IP |
| Jellyfin | Networking > LAN networks | `192.168.0.0/24` | Only the home LAN is local; tailnet clients (100.x) count as remote |
| Jellyfin | Playback > Internet streaming bitrate limit | 7.5 Mbps | Fits the ~10 Mbps home upload; 1080p is kept from about 7 Mbps up (5 Mbps drops to 720p) |
| Jellyfin | Transcoding > Hardware acceleration | Intel Quick Sync (QSV), device `/dev/dri/renderD128`; hardware decoding on for H.264, HEVC, HEVC 10-bit, VP9, and AV1; hardware encoding on; Tone mapping on | The worker's GPU transcodes, so remote streams don't load the CPU |
| Jellyfin | Transcoding > Allow encoding in HEVC | On | HEVC gives better quality at the same remote bitrate |
| Seerr | Settings > General > Application URL | `https://seerr.<publicDomain>` | Links in emails and the app point at the public name |
| Seerr | Settings > General > Enable Proxy Support | On | Trust Traefik's `X-Forwarded-For`, so Seerr logs real client IPs |
| Seerr | Settings > Jellyfin > External URL | `https://<publicDomain>` | "Play on Jellyfin" opens the public name, which works everywhere |
| Dispatcharr | Plugins > Automap Channelarr (from the Dispatcharr/Plugins catalog) | Enabled; Rules `Pluto TV; Samsung TV Plus = 1 -> Free TV`; Run automatically after each M3U refresh on | Turns the two playlists the `livetv-playlists` job writes into channels: one per name, with the other provider's stream as a failover. It keeps existing channels' numbers; new ones go in `Free TV` from 1 |
| Dispatcharr | Settings > Stream Settings > Default Stream Profile | `Streamlink HLS`: `streamlink`, `--http-header User-Agent={userAgent} --hls-audio-select 'english [original]' --ffmpeg-fout mpegts --stdout hls://{streamUrl} best` | One quality plus audio (FFmpeg relays every variant); `hls://` because Samsung's links lack `.m3u8`; skips Pluto's audio-description track. New channels have no profile of their own |
| Dispatcharr | Settings > Network Access | M3U/EPG and Streams: the pod CIDR, `127.0.0.0/8`, `::1/128` | Channel list, guide and streams reach only Jellyfin inside the cluster |
| Dispatcharr | EPG sources | `Pluto TV` `https://i.mjh.nz/PlutoTV/us.xml.gz`, `Samsung TV Plus` `https://i.mjh.nz/SamsungTVPlus/us.xml.gz`, refresh every 2 h | The guides reach only a few hours ahead |
| Dispatcharr | Settings > Reverse Proxy Auth | On, header `X-Auth-Request-Preferred-Username` | Signs in the Dispatcharr user matching your Keycloak username; trusted only from `DISPATCHARR_TRUSTED_PROXIES` (set in the chart) |
| SABnzbd | Config > Servers | Your Usenet provider, SSL on port 563, connections at or under the plan's limit | The provider's login lives here, not in the chart |
| SABnzbd | Config > Folders | Temporary `/data/usenet/incomplete`, Completed `/data/usenet/complete` | Same `/data` mount as Radarr and Sonarr, so imports are a rename, not a copy |
| SABnzbd | Config > Categories | `movies` and `tv`, both folder `Default` | Radarr and Sonarr each send their category and import only their own downloads |
| SABnzbd | Config > Special > `host_whitelist` | `sabnzbd, sabnzbd.media.svc.cluster.local, sabnzbd.<tailnet>` | SABnzbd refuses hostnames it doesn't know: Radarr and Sonarr use the cluster name, the browser the tailnet name |
| SABnzbd | Config > General > Security | No username or password | Keycloak (forward auth) is the only sign-in; Radarr, Sonarr, and Homepage use the API key |
| SABnzbd | Config > Special > `local_ranges`; Config > General > External internet access | `10.42.0.0/24, 100.64.0.0/10, fd7a:115c:a1e0::/48` (`network.serverPodCIDR` and the tailnet's IPv4 and IPv6 ranges); "API (full)" (`inet_exposure = 3`) | Only Traefik's node, carrying a tailnet client in `X-Forwarded-For`, gets the web UI; every other pod (Radarr, Sonarr, Homepage on the worker) gets the API only, with the key. SABnzbd reads `X-Forwarded-For` only after the direct caller passed as local, so a worker pod can't spoof it. The API can't set either one: use the page, or edit `sabnzbd.ini` and restart the pod. Re-check after pod ranges change |
| SABnzbd | Config > Servers > Articles per request | 8 | Newshosting answers in ~280 ms through the tunnel; pipelining keeps the connections busy |
| Radarr, Sonarr | Settings > Download Clients | SABnzbd at `sabnzbd.media.svc.cluster.local:8080`, category `movies` (Radarr) or `tv` (Sonarr) | The only download client |
| Pi-hole | Lists | OISD big (`https://big.oisd.nl/`) only | Curated for few false positives; it covers most of StevenBlack's hosts. It lets a few Google ad hosts through (`ad.doubleclick.net`, `adservice.google.com`): add StevenBlack back to block those |
| Prowlarr | Indexers | altHUB and NinjaCentral (Newznab), no torrent indexers, no indexer proxies | Prowlarr syncs them to Radarr and Sonarr; Usenet indexers use an API key, so no Cloudflare solver is needed |
| Radarr, Sonarr | Settings > Profiles > HD-1080p | TRaSH tiers (WEB and Bluray groups); `x265 (HD)` custom format at -10000 | 1080p x265 is almost always a re-encode of a WEB-DL, and 10-bit HEVC makes some Jellyfin clients transcode. The format matches `[xh][ ._-]?265\|\bHEVC` in the title, except 2160p |
| Sonarr | Settings > Quality > WEBDL-1080p, WEBRip-1080p, Bluray-1080p | Preferred 95, max 130 MB/min | Streaming 1080p WEB-DLs (Apple TV+ about 95 MB/min) were over the old 35 cap, so every 1080p release was turned down |
| Radarr, Sonarr | Settings > Media Management | Import extra files `srt,ass,ssa,sub,idx`; delete empty folders on | Keeps subtitles that come as separate files; cleans up after upgrades |
| Radarr, Sonarr | Settings > Media Management > Minimum Free Space | 10240 MB | Imports are a rename on the same disk and use no space, but the check subtracts the file size anyway. At 50 GB, finished downloads sat in `usenet/complete` with "Not enough free space" once the disk was under about 65 GB free. The disk-low alert (15%) is the real guard |
| Radarr, Sonarr, Prowlarr | Settings > General > Authentication | External | Keycloak (forward auth) is the only sign-in; the API still needs its key |
| Keycloak | homelab realm > Users | Your user, in group `admins`, email verified | The realm import creates groups and clients, not users; the master realm is only for administering Keycloak |

<!-- vale Google.WordListCase = YES -->

SABnzbd's own Restart (page or API) can leave it stopped inside the
linuxserver image, because s6 doesn't bring back the re-spawned process.
Restart the pod instead:

```bash
kubectl -n media rollout restart deploy/sabnzbd
```

At home, use `jellyfin.home.arpa`. Tailnet clients are always remote, so
`ts.net` gets the bitrate cap even on the LAN.

<a id="keycloak"></a>

## 🔑 Keycloak

<!-- vale Google.WordListCase = NO -->
<!-- vale Google.WordList = NO -->

*   Admin console: `https://auth.<tailnet>/admin/`. It's for the `admins` group
    only, and never public. Helm generates its database and bootstrap passwords
    and every client secret on first install, and keeps them in the
    `keycloak-secrets` and `oidc-clients` Secrets.
*   Sign-in lifetime: `apps.keycloak.sso.session` sets 30 min idle and 8 h
    max. oauth2-proxy's cookie ends at the max, and oauth2-proxy rechecks with
    Keycloak every 5 min. As a result, Keycloak's idle timeout, a sign-out, or
    a disabled user takes effect in every app within 5 min. `/oauth2/sign_out`
    on any app ends the Keycloak session too.

<!-- vale Google.WordList = YES -->
<!-- vale Google.WordListCase = YES -->

*   Live realm limits: the realm import sets the same limits, but only for a
    new realm. On the live realm, set them in Realm settings > Sessions (SSO
    Session Idle 30 min, SSO Session Max 8 h).
*   Your user signs in with a password and a one-time code, from an OTP
    credential set up on the user. The realm import doesn't require one, so
    set it up again on a rebuilt realm.
*   Pi-hole has no password of its own (`FTLCONF_webserver_api_password` is
    empty). It can't trust Keycloak's headers, so Keycloak is its only
    sign-in, and only Traefik and Homepage can reach its web port.
*   Protected apps: apps behind sign-in are listed in
    `apps.keycloak.sso.protect`. One shared oauth2-proxy (namespace `auth`)
    guards them all with a single cookie for the tailnet domain. It uses the
    Keycloak client of the `sso.client` app (`homepage`, client ID `home`).
    Sign-in completes at `home.<tailnet>/oauth2/callback` and returns to the
    app. Adding an app needs only its name in `protect`.

<a id="kubectl"></a>

## ⌨️ kubectl

Use kubectl through the Tailscale operator's API proxy, with no credential on
disk:

```bash
tailscale configure kubeconfig tailscale-operator
kubectl auth whoami
```

The first requests after an install can time out while the proxy gets its
certificate.

For break-glass access, SSH to the server and use its `~/.kube/config`.
