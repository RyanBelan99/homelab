# 📍 0006. Cilium Node IPAM for LoadBalancer IPs

- **Status:** Accepted (2026-11-27)
- **Date:** 2026-11-27 (0cf8f89; cutover run on 2026-11-25)

## 🧭 Context

With ServiceLB off ([0005](0005-cilium.md)), the two LoadBalancer Services, Traefik and Pi-hole,
still need the server's LAN IP, `192.168.0.34`: the router forwards 443 there, Pi-hole answers
`home.arpa` names with it, and the tailnet DNS points at it. Both use `externalTrafficPolicy: Local`,
in different namespaces, with different selectors.

## ✅ Decision

- Cilium Node IPAM (`nodeIPAM.enabled: true`, `defaultLBServiceIPAM: nodeipam`): each LoadBalancer
  Service gets the IP of the node running its pods, as ServiceLB did. Traefik and Pi-hole are pinned
  to the server, so both report `192.168.0.34`.
- kube-proxy, not Cilium, keeps DNATing `192.168.0.34` on 53, 80 and 443.

## ⚖️ Alternatives considered

- Cilium LB-IPAM: rejected; it won't share one IP across namespaces between two `Local`-policy
  Services with different selectors (`docs/cilium-cutover.md`, Design).
- MetalLB: no record that it was evaluated. Reason not recorded at the time; Node IPAM is built
  into Cilium, which was already being installed.
- Keep ServiceLB: its svclb pods rely on hostPort, which Cilium without kube-proxy replacement
  doesn't serve (`docs/cilium-cutover.md`, Design).

## 📈 Consequences

- Good: no IP pool to manage and no extra component; the IP follows the node, as before.
- Good: the cutover kept Traefik and Pi-hole on the same IP, so router, DNS and tailnet config stayed unchanged.
- Given up: a Service's IP depends on where its pods run; moving Traefik or Pi-hole off the server changes it.
- Given up: no floating virtual IP; the server's IP is the only front door.
- Check: `cilium-operator` logs mention node IPAM for `pihole/pihole` and `traefik/traefik`; the
  Service status alone proves nothing, since ServiceLB's old status stays.
- Only the LAN IP is DNATed: a client using the Pi's tailnet `100.x` address for DNS would stop working.

## 🔗 References

- `chart/templates/cilium.yaml` (`nodeIPAM`, `defaultLBServiceIPAM`), `chart/values.yaml` (`nodes:` comment)
- `docs/cilium-cutover.md` (Design, W8), `docs/host-config.md` (Cilium), `docs/settings-audit-2026-11-25.md` (`cilium-nodeipam` agreed keep)
- Commit: 0cf8f89
