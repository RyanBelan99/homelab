# 🔏 0003. Let's Encrypt via DNS-01 on a free dynamic-DNS name

- **Status:** Accepted (2026-11-18)
- **Date:** 2026-11-18 (1cc0594)

## 🧭 Context

Public Jellyfin and Seerr ([0002](0002-tailscale-admin-access.md)) need a public name and a
trusted certificate. The home IP is dynamic, and the router forwards only TCP 443, so an
HTTP-01 challenge on port 80 is not available.

## ✅ Decision

- The public name is `secrets.publicDomain` (`<publicDomain>`) on DuckDNS (`public.provider: duckdns`;
  `desec` is the other supported code, valid for both lego and ddns-updater).
- `ddns-updater` (`qmcgaw/ddns-updater:v2.10.0`, on the server, no web UI) keeps the record on the
  home IP and checks it against `1.1.1.1`, not Pi-hole's local answer.
- Traefik gets the certificate from Let's Encrypt by DNS-01, with two resolvers, `le-staging` and
  `le` (`public.certResolver: le`). The challenge check uses public resolvers (`1.1.1.1`, `9.9.9.9`),
  and the propagation timeout is 300 s because free DNS hosts can be slow.
- One certificate covers every public name: each public IngressRoute lists the same domains,
  since DuckDNS holds one TXT record and challenges are solved one at a time.
- `acme-<resolver>.json` lives on a persistent volume, since Let's Encrypt limits reissuing a name.

## ⚖️ Alternatives considered

- HTTP-01: would need port 80 open; the commit and docs keep port 80 closed to the internet.
- Tailscale Funnel's `ts.net` certificate: dropped with Funnel ([0002](0002-tailscale-admin-access.md)).
- A paid domain or another DNS host: reason for choosing a free dynamic-DNS host is not recorded
  at the time, beyond `values.yaml` calling it "a free dynamic-DNS name".

## 📈 Consequences

- Good: port 80 stays off the internet; no cost; the record follows IP changes.
- Good: switching provider is one value, as long as both lego and ddns-updater support its code.
- Given up: depends on DuckDNS uptime and its single TXT record; a Grafana alert fires when the
  certificate nears expiry ("renewal (DuckDNS or Let's Encrypt) is failing").
- Moving from `le-staging` to `le` needs `/data/acme-le-staging.json` deleted and Traefik restarted.
- The DNS API token sits in the `public-dns` and `ddns-updater` Secrets.

## 🔗 References

- `chart/values.yaml` (`public:`), `chart/templates/public.yaml`, `chart/templates/traefik.yaml`
- `docs/host-config.md` (Public HTTPS)
- Commit: 1cc0594
