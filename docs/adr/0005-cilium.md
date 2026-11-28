# 🐝 0005. Cilium replaces flannel, the k3s policy controller and ServiceLB

- **Status:** Accepted (2026-11-27)
- **Date:** 2026-11-27 (0cf8f89; cutover run on 2026-11-25)

## 🧭 Context

k3s shipped flannel (VXLAN), its kube-router NetworkPolicy controller and ServiceLB. Reason for
replacing them is not recorded at the time beyond what Cilium adds here: a NetworkPolicy engine
with Hubble flow visibility and drop inspection. It needs kernel BTF, hence [0004](0004-ubuntu-on-the-pi.md).

## ✅ Decision

- Cilium 1.20.4 (`cilium.enabled: true`), installed by k3s's helm-controller with `bootstrap: true`.
  k3s runs with `flannel-backend: none`, `disable-network-policy: true` and `servicelb` disabled.
- kube-proxy stays (`kubeProxyReplacement: false`): it serves Services for traffic from every
  interface, including `tailscale0` and the node itself (`tailscale serve`).
- Native routing on the wired LAN (`routingMode: native`, `autoDirectNodeRoutes`), no tunnel;
  pod ranges from the node objects (`ipam: kubernetes`), so the server keeps `10.42.0.0/24`.
- `devices` are wired NICs only, never `tailscale0` or Wi-Fi. `policyCIDRMatchMode: nodes`, as kube-router matched.
- LoadBalancer IPs from Node IPAM ([0006](0006-node-ipam.md)). Operator pinned to the server.
- No Envoy (`l7Proxy: false`): untested on the worker's 16 KiB pages, and nothing needs L7 policy.
- Hubble relay and UI on the worker (the Pi's 4 GB is tight), at `hubble.<tailnet>` behind Keycloak.

## ⚖️ Alternatives considered

- Keep flannel and kube-router: superseded; no reason recorded beyond the above.
- Kube-proxy replacement: rejected; kube-proxy already DNATs the LAN IP and serves tailnet and
  node-local traffic. Cilium without it does not serve hostPort, which no pod but ServiceLB's used.
- VXLAN tunnel: not chosen; both nodes are wired on one LAN.

## 📈 Consequences

- Good: Hubble shows dropped flows; policy, routing and LoadBalancer IPs come from one component.
- Given up: `cilium.enabled: false` now removes the only pod network: roll back by the runbook only.
- Given up: Traefik trusts the server's `cilium_host` IP (`network.podGateway`), which must be rechecked after a Pi reboot.
- Given up: ufw needs route rules for pod traffic (FORWARD) and ports 4240 and 4244 from the worker.
- Risk taken: Cilium on 16 KiB-page arm64 had no reports either way; a bpftool probe passed on 2026-11-25.
- Any change under `valuesContent` re-runs the install job and restarts the agents one node at a time.

## 🔗 References

- `chart/templates/cilium.yaml`, `chart/values.yaml` (`cilium:`, `network.podGateway`), `scripts/server.sh`
- `docs/cilium-cutover.md` (runbook, abort checks, rollback), `docs/host-config.md` (Cilium)
- Commit: 0cf8f89
