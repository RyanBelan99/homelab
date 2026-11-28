# 🗄️ 0015. Node-bound local PersistentVolumes and default-deny ingress NetworkPolicies

- **Status:** Accepted (2026-11-18)
- **Date:** 2026-11-18 (d27755e)

## 🧭 Context

- With two nodes, an app's data lives on one node's disk under `/mnt/config` or `/mnt/data`. Until
  d27755e each app mounted its folder as a `hostPath` volume. A hostPath does not tie a pod to the
  node that holds the data, and Keycloak's Postgres used `DirectoryOrCreate`, so on another node it
  could start with an empty database.
- Pods also had no ingress limits: any pod could reach any app, including SABnzbd, which has no
  login of its own (Keycloak forward auth is its only sign-in).

## ✅ Decision

- Every app folder under `/mnt/config` and `/mnt/data` is an entry in `storage.volumes`
  (`chart/values.yaml`). `storage.yaml` renders, per entry, a `local` PersistentVolume with required
  `nodeAffinity` on the app's node, pre-bound by `claimRef` to one PersistentVolumeClaim.
- StorageClass `local-config` uses `no-provisioner`, `WaitForFirstConsumer` and `Retain`; each
  PersistentVolume and claim carries `helm.sh/resource-policy: keep`. Nothing is provisioned,
  copied or deleted.
- `networkpolicies.yaml` puts `default-deny-ingress` in each app namespace (traefik, dashboard,
  media, auth, pihole, crowdsec, observability, backup), then allows only the flows each app uses,
  mapped from live connection tracking. Egress stays open. SABnzbd accepts only Traefik, Homepage,
  Radarr, Sonarr and Prowlarr.
- The policies are plain `networking.k8s.io/v1` objects, so they carried over from k3s's policy
  controller to Cilium, which enforces them since the 2026-11-25 cutover.

## ⚖️ Alternatives considered

- Keep `hostPath` plus a `nodeSelector`: the record says only that the folders were hostPath before
  and why that was unsafe for Keycloak. Reason not recorded at the time for not choosing a
  provisioner such as k3s's `local-path` (which Pi-hole, Traefik's certificates and the CrowdSec
  chart still use for their own claims: `pihole.yaml`, `traefik.yaml`, `crowdsec.yaml`).
- No other policy model (allow-all with deny lists, egress rules, Cilium-specific policies) is
  recorded as considered. Keeping to v1 objects so they would carry over to Cilium is stated in
  d27755e.

## 📈 Consequences

- Good: a pod can only run where its folder is and never starts empty on another node. Data stays
  in place across chart uninstall.
- Good: a pod reaches another app only through a listed flow, so SABnzbd's missing login is not
  open to the cluster.
- Given up: moving an app is manual: scale to 0, copy the folder, change its entry, scale up
  (`docs/host-config.md`).
- Given up: a new app that another app or Homepage calls needs its flow added in
  `networkpolicies.yaml`, or it is silently blocked.
- Not covered: kube-system, tailscale and vpn-exit namespaces, and egress.
- Trap: where an old `kubectl apply` still owns a volume, `helm upgrade` fails with "may not specify
  more than 1 volume type" until a JSON patch removes the old field (`docs/host-config.md`).
- The 2026-11-25 settings audit kept `storage-class`, `storage-pv-prebind` and every `netpol-*`
  setting.

## 🔗 References

- `chart/templates/storage.yaml`, `chart/templates/networkpolicies.yaml`,
  `chart/templates/_helpers.tpl` (`configVolume`, `dataVolume`, `claimName`)
- `chart/values.yaml` (`storage`, `networkPolicies`), `docs/host-config.md` ("Storage and network
  policies")
- `docs/settings-audit-2026-11-25.md` ("Agreed: keep")
- Commits: d27755e (introduced), 0cf8f89 (enforced by Cilium)
