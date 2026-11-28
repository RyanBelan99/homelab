# 🐝 Cilium cutover (Phase 3b)

Cilium replaces flannel, k3s's network policy controller and ServiceLB; k3s's kube-proxy stays.
Live since 2026-11-25 ([`cilium.yaml`](../chart/templates/cilium.yaml), `cilium.enabled: true`): this is the runbook as run, kept for the rollback.
Researched and checked on 2026-11-25 (both kernels, k3s v1.36.2, Cilium 1.20.4).

**Who runs what:** 🤖 Claude (`sudo -n` works on the Pi; kubectl as `ssh pi 'sudo k3s kubectl …'`,
which doesn't depend on the Tailscale operator). 🧑 You: anything with sudo on centralbook (it
asks for a password), the Tailscale and Grafana consoles, and phone checks.

## 🚦 Gate (run again on the day: both nodes take automatic security updates)

```bash
ls -l /sys/kernel/btf/vmlinux; getconf PAGESIZE; stat -fc %T /sys/fs/cgroup
grep -E '^CONFIG_(BPF|BPF_SYSCALL|BPF_JIT|BPF_EVENTS|NET_CLS_BPF|NET_CLS_ACT|NET_SCH_INGRESS|CGROUP_BPF|PERF_EVENTS|SCHEDSTATS|DEBUG_INFO_BTF|CRYPTO_SHA1|CGROUPS|IP_SET|NETFILTER_XT_SET|NETFILTER_XT_MATCH_COMMENT|IP_SET_HASH_IP|FIB_RULES|NETFILTER_XT_TARGET_CT|NETFILTER_XT_MATCH_ADDRTYPE)=' /boot/config-$(uname -r)
modinfo -F filename cls_bpf sch_ingress xt_set ip_set_hash_ip xt_comment xt_addrtype xt_CT
```

Expect: BTF present, `cgroup2fs`, every option `=y` or `=m`, every module file found. Page size
is 4096 on the Pi and 16384 on the worker. Nobody has reported Cilium on 16 KiB-page arm64
either way: that is the one untested risk, so B1 probes it and the window has an abort check.

## 🧭 Design

- Native routing on the LAN (both nodes wired on 192.168.0.0/24), pod ranges from the node
  objects (`ipam: kubernetes`): the server keeps `10.42.0.0/24`, which Grafana's sign-in trusts.
- kube-proxy stays: it serves Services for traffic from every interface, including
  `tailscale0` (tailnet DNS to Pi-hole, members reaching the public name) and the node itself
  (`tailscale serve`). kube-proxy already DNATs 192.168.0.34 on 53, 80 and 443, so Pi-hole and
  Traefik keep answering once ServiceLB is gone. Only the LAN IP is DNATed: a client using the
  Pi's tailnet `100.x` address for DNS would stop working (Tailscale's DNS uses 192.168.0.34).
- Traefik and Pi-hole keep the server's IP through Node IPAM (`defaultLBServiceIPAM: nodeipam`),
  which reports the IP of the node running each Service's pods, as ServiceLB does. LB-IPAM
  can't: it won't share one IP across namespaces between two `Local`-policy Services with
  different selectors.
- No pod but ServiceLB's uses hostPort; Cilium without kube-proxy replacement doesn't serve
  hostPort, so a future hostPort pod would silently not work.
- `policyCIDRMatchMode: nodes`, so ipBlocks match the nodes as kube-router did (the worker's
  host resolves through Pi-hole). Pods are never matched by an ipBlock: `traefik-entrypoints`
  and Pi-hole admit them by namespace.
- No Envoy (untested on 16 KiB pages). Hubble relay and UI run on the worker (the Pi's 4 GB is
  tight); the relay reads every agent on 4244/tcp. The UI is at `https://hubble.<tailnet>` behind the
  Keycloak sign-in (route and Home tile in values `apps.hubble`); without it, `kubectl -n kube-system port-forward svc/hubble-ui 12000:80`, then
  http://localhost:12000. Without the relay (window checks), per node:
  `ssh pi 'sudo k3s kubectl -n kube-system exec <cilium pod> -c cilium-agent -- hubble observe --verdict DROPPED --last 200'`.
- Renders five images: `quay.io/cilium/cilium:v1.20.4@sha256:20fe92e4c86641233a450098c158d2d29085f3419931ab6bf681d2485dedf16e`,
  `quay.io/cilium/operator-generic:v1.20.4@sha256:7a7a3489dc66ad67e420d285c8a8d2e169b0957ad15e120f593d27081bf38d82`,
  and on the worker only `quay.io/cilium/hubble-relay:v1.20.4@sha256:cb23408209697ed30d2bc462e1f01eb622ea4423a891458f78bc88d7255bbfc1`,
  `quay.io/cilium/hubble-ui-backend:v0.13.6@sha256:83b3fc763f3d49948c306bf49b08277383e195904b9ca5c0c0022b2112628787`,
  `quay.io/cilium/hubble-ui:v0.13.6@sha256:049a80a03585c043d0c3121bdc518c72b0fd42bae07e4bcce0fdb8f1e88041d0`.
  The bootstrap install job runs on the Pi with `rancher/klipper-helm:v0.11.1-build20260615`.

## ✅ Before the window (any day, nothing goes down)

| # | Who | Step |
|---|---|---|
| B1 | 🧑 | 16 KiB probe on centralbook: `sudo k3s crictl pull <cilium image>`, then run it by its digest-only name (containerd drops the tag): `sudo k3s ctr -n k8s.io run --rm --privileged --net-host quay.io/cilium/cilium@sha256:20fe92e4c86641233a450098c158d2d29085f3419931ab6bf681d2485dedf16e bpfprobe bpftool feature probe kernel \| grep -E '(program_type\|map_type) (sched_cls\|sched_act\|cgroup_sock_addr\|lru_hash\|lpm_trie\|perf_event_array\|ringbuf) is'`. Every line must say "is available". Passed on 2026-11-25 (all ten checked types available) |
| B2 | 🧑 | centralbook: `sudo k3s crictl pull` the operator, hubble-relay, hubble-ui-backend and hubble-ui images |
| B3 | 🤖 | Pi: `sudo k3s crictl pull` both Cilium images and `rancher/klipper-helm:v0.11.1-build20260615` |
| B4 | 🤖 | Rollback material on the Pi: `sudo cp -a /etc/rancher/k3s/config.yaml /etc/rancher/k3s/config.yaml.flannel` (it also holds `write-kubeconfig-mode: "0600"`, which `server.sh` doesn't write); `sudo ufw status numbered > ~/ufw-flannel.txt`; the current `scripts/server.sh` copied to `~/server-flannel.sh` |
| B5 | 🤖 | `helm template homelab chart -n homelab -f secrets/secrets.yaml --set cilium.enabled=true --show-only templates/cilium.yaml` (the output holds only the HelmChart, no secrets), add `app.kubernetes.io/managed-by: Helm` and the `meta.helm.sh/release-name: homelab` / `release-namespace: homelab` annotations so the later `helm upgrade` adopts it, copy it to the Pi as `~/cilium-helmchart.yaml`, `kubectl apply --dry-run=server` it |

## ⏱️ The window (T0 = W3; abort checks below; roll back at T+45 without W8 passing)

| # | Who | Step |
|---|---|---|
| W0 | 🤖🧑 | Gate again on both nodes. Fresh `backup-centralpi` and `backup-centralbook` runs succeed. Tell other sessions: no `helm upgrade` and no `server.sh` run until W9 (a re-run in between writes the flannel config back). 🧑 **The Mac's only DNS is Pi-hole (DHCP)**: set it by hand for the window, or this session loses its connection at W3: `sudo networksetup -setdnsservers Wi-Fi 1.1.1.1 9.9.9.9` (other LAN devices lose DNS from W3 to W6). 🧑 Grafana > Alerting > Silences, 90 min (or accept Telegram noise). 🧑 Optional, for tailnet devices away from home: Tailscale admin > DNS, add `1.1.1.1` as a second nameserver |
| W1 | 🤖 | Pi, harmless while flannel runs: write `/etc/rancher/k3s/config.yaml` as `disable: [traefik, servicelb]`, `flannel-backend: none`, `disable-network-policy: true`, `write-kubeconfig-mode: "0600"`. `sudo ufw route allow from 10.42.0.0/16 comment 'pods (native routing)'`, `sudo ufw route allow to 10.42.0.0/16 comment 'pods (native routing)'`, `sudo ufw allow from 192.168.0.128 to any port 4240 proto tcp comment 'cilium health'`, `sudo ufw allow from 192.168.0.128 to any port 4244 proto tcp comment 'hubble relay'` |
| W2 | 🧑 | centralbook: `sudo systemctl stop k3s-agent`. Its containers keep running, but within about 40 s the worker's pods drop out of their Services: **worker apps are down from here**. The agent stays down until the server is on the new config (an agent takes its CNI settings from the running server when it starts). Keep W2 to W3 under 5 minutes, or Homepage (no node pin) is evicted to the Pi |
| W3 | 🤖 | **T0.** Pi: delete the flannel rules by text (`sudo ufw delete allow in on cni0`, `sudo ufw delete allow from 192.168.0.128 to any port 8472 proto udp`), then `sudo systemctl stop k3s && sudo reboot`. Not `k3s-killall.sh`: it clears Tailscale's advertised routes. After boot: no `flannel.1` or `cni0` in `ip -br link`, `tailscale status` online |
| W4 | 🤖 | Pi: `sudo k3s kubectl apply -f ~/cilium-helmchart.yaml` (the operator is pinned to the Pi, so it can't land on the stopped worker). Wait for `job/helm-install-cilium` Complete, the Pi's cilium pod Ready and `/etc/cni/net.d/05-cilium.conflist`. **Abort check T+20:** Pi agent not Ready, roll back |
| W5 | 🧑 | centralbook: `sudo reboot`. The agent starts against the new server config. **Abort check:** the worker's cilium agent Ready within 10 min of boot (🤖 from the Pi: `kubectl -n kube-system exec <cilium pod on centralbook> -c cilium-agent -- cilium-dbg status --brief` OK); a crash-looping agent there (16 KiB pages) means roll back, there is no half state. Then 🧑 `sudo restorecon -Rv /opt/cni /etc/cni` and `sudo ausearch -m AVC -ts boot \| grep -E 'cni\|cilium'` (expect nothing) |
| W6 | 🤖 | Converge: `ds/cilium` 2/2, `deploy/cilium-operator`, `deploy/hubble-relay` and `deploy/hubble-ui` 1/1, both nodes Ready. Delete the `svclb-*` DaemonSets in kube-system. Delete pods without a CiliumEndpoint (`kubectl get cep -A` against `kubectl get pods -A -o wide`, skipping hostNetwork pods). Restart Traefik last, once CoreDNS answers (its CrowdSec plugin downloads from GitHub at start); restart `deploy/observability` (kube-state-metrics keeps stale objects). Routes: `10.42.1.0/24 via 192.168.0.128 dev eth0 proto kernel` on the Pi and the reverse on the worker. The relay sees both nodes (`hubble-relay` logs, or `cilium-dbg status` "Hubble: Ok"). Note pods that moved to the Pi while the worker was away (Homepage has no node pin) |
| W7 | 🤖 | Traefik's trusted proxy, before any client-IP check. The cilium_host IP (Cilium 1.20 doesn't write the node annotation by default): `sudo k3s kubectl get ciliumnode centralpi -o jsonpath='{.spec.addresses[?(@.type=="CiliumInternalIP")].ip}'`, cross-checked with `ip -4 -br addr show cilium_host`. Guard: both equal, non-empty, inside 10.42.0.0/24 (an empty value renders a `/32` trusted IP and breaks Traefik's web entrypoint). Delete the Pi's cilium pod once and check the IP stays. Then `helm upgrade` with `cilium.enabled: true` and `network.podGateway` set to it: Helm adopts the HelmChart. Until this lands, `tailscale serve` traffic shows the cilium_host IP |
| W8 | 🤖🧑 | Smoke test: Node IPAM owns the LoadBalancer IPs (`cilium-operator` logs mention node IPAM for `pihole/pihole` and `traefik/traefik`; `kubectl get svc -A \| grep LoadBalancer` shows 192.168.0.34 for both; the status alone proves nothing, since ServiceLB's old one stays); `dig @192.168.0.34 home.arpa` from the LAN and 🧑 from a tailnet phone on cellular; 🧑 the worker's own host resolves (`resolvectl query home.arpa && resolvectl query quay.io` on centralbook) and no worker pod is in ImagePullBackOff (six pull Always); `tailscale debug prefs` still advertises 192.168.0.0/24; public HTTPS from cellular; `tailscale serve` names; kubectl through the Tailscale operator; Keycloak sign-in; CrowdSec and Traefik logs show real client IPs, `tailscale serve` included, and `cscli decisions list` holds no ban on the cilium_host IP; from a tailnet device reach Pi-hole, Traefik, the operator API and the Proton exit, and `hubble observe --to-ip 100.64.0.0/10 --verdict DROPPED` stays empty (Tailscale's fwmark bits and Cilium's identity marks could collide); `hubble observe --verdict DROPPED` shows nothing unexpected; a Live TV channel plays in Jellyfin; the Proton exit node works; a backup job run |
| W9 | 🤖🧑 | `server.sh`: the config block (with `write-kubeconfig-mode: "0600"`), the ufw block (route rules, 4240 and 4244 in, cni0 and 8472 out), drop the `svccontroller.k3s.cattle.io/enablelb` label line (the label stays on the node, harmless). 🧑 Mac DNS back to DHCP (`sudo networksetup -setdnsservers Wi-Fi Empty`), remove `1.1.1.1` from Tailscale DNS if added, flush the Mac's cache (`sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder`); unsilence Grafana. Release the hold on other sessions. At the Pi's next reboot, check cilium_host keeps the same IP (after a reboot it is restored from the CiliumNode, not `/run`); if it changes, redo W7's `podGateway` |

**Downtime (estimated):** front door (Pi-hole, home.arpa, public HTTPS, `tailscale serve`,
CrowdSec, the Proton exit) from W3 until Traefik restarts in W6: about 10-20 minutes with
images pre-pulled. Worker apps (Jellyfin, Live TV, the arrs, Seerr, Grafana) from W2 until the
worker's agent is Ready in W5: about 20-30 minutes. The Pi's own Tailscale subnet router and
exit node: only while the Pi reboots. Worst case with rollback: about 60-75 minutes.

## ↩️ Rollback (Pi first, then the worker)

1. With k3s running on the Pi, always on the Pi (the Mac's kubectl goes through the Tailscale
   operator, a pod that needs the pod network): `sudo k3s kubectl -n kube-system delete
   helmchart cilium` and wait for the cilium pods to go (if it hangs on the finalizer, clear it
   and delete `ds/cilium` and `deploy/cilium-operator`). Then remove Cilium's taint, or a node
   whose agent never got Ready stays unschedulable on flannel:
   `sudo k3s kubectl taint nodes --all node.cilium.io/agent-not-ready-` (ignore "not found").
   Once flannel is back (step 5), set `cilium.enabled: false` and `network.podGateway: 10.42.0.1`
   (flannel's gateway) in values and `helm upgrade` from the Mac, so the release matches again.
   Don't `helm rollback` to 55: it also undoes every upgrade made since.
2. Pi config and firewall (until `scripts/server.sh` in git is reverted, run only
   `~/server-flannel.sh`: the repo's `server.sh` writes `flannel-backend: none` back): `sudo cp -a /etc/rancher/k3s/config.yaml.flannel /etc/rancher/k3s/config.yaml`;
   `sudo ufw allow in on cni0 comment 'k3s pod bridge'`;
   `sudo ufw allow from 192.168.0.128 to any port 8472 proto udp comment 'flannel vxlan'`;
   `sudo ufw route delete allow from 10.42.0.0/16`; `sudo ufw route delete allow to 10.42.0.0/16`;
   `sudo ufw delete allow from 192.168.0.128 to any port 4240 proto tcp`;
   `sudo ufw delete allow from 192.168.0.128 to any port 4244 proto tcp`; then compare the
   rules (not the numbers) with `~/ufw-flannel.txt`.
3. Pi: `sudo systemctl stop k3s`; `sudo rm -f /etc/cni/net.d/05-cilium.conflist
   /etc/sysctl.d/99-zzz-override_cilium.conf /opt/cni/bin/cilium-cni`; `sudo reboot` (it clears cilium_host, cilium_net,
   Cilium's iptables chains and bpffs pins). Wait until it is Ready on flannel.
4. 🧑 centralbook, only after that: `sudo systemctl stop k3s-agent`, the same `rm`, `sudo reboot`.
   ServiceLB comes back (the node keeps the enablelb label), flannel reuses its node
   annotations; Cilium CRDs, annotations and `/opt/cni/bin/cilium-cni` stay, inert.
5. Check: no taints from step 1 (`kubectl get nodes -o custom-columns=N:.metadata.name,T:.spec.taints`),
   `flannel.1` and `cni0` on both nodes, `svclb-*` 1/1, `dig @192.168.0.34`, public HTTPS;
   restart Traefik once CoreDNS answers. 🧑 Mac DNS back to DHCP and Grafana unsilenced.
6. Broken datastore: restore the server from the stick (docs/backups.md), using
   `~/server-flannel.sh` and then `config.yaml.flannel`.
