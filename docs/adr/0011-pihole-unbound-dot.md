# 🧱 0011. Pi-hole with an unbound sidecar forwarding only over DNS-over-TLS; OISD as the only list

- **Status:** Accepted (2026-07-20); list choice amended 2026-11-27
- **Date:** 2026-07-20 (b33083e); OISD only since 2026-11-27 (0cf8f89)

## 🧭 Context

- Pi-hole is the DNS for the home LAN and, through the Tailscale admin console's nameserver
  setting, for the tailnet. It first forwarded in plain text to `1.1.1.1;9.9.9.9` (b33083e diff).
- It ran with two block lists, StevenBlack and OISD big. In the 2026-11-25 settings audit both
  reviewers agreed on simplify (`pihole-adlist-oisd`); judge A's reason: the lists overlap heavily
  (OISD is a curated, low-false-positive superset of most of StevenBlack), cost gravity memory on a
  4 GB Pi, and caused false positives such as the customer.io allow rule.

## ✅ Decision

- An unbound sidecar in the Pi-hole pod listens on `127.0.0.1:5053`; Pi-hole's only upstream is
  `FTLCONF_dns_upstreams=127.0.0.1#5053`, set in env because "env wins on every restart".
- unbound forwards the root zone with `forward-tls-upstream: yes` to Cloudflare and Quad9 on port
  853, each with its TLS server name. "DNS-over-TLS only: no plaintext fallback."
- OISD big (`https://big.oisd.nl/`) is the only block list; the customer.io allow was dropped
  because OISD doesn't list it.

## ⚖️ Alternatives considered

- CoreDNS as the forwarder: rejected because unbound takes a per-upstream TLS server name
  (`#hostname`), per the original `05-unbound-configmap.yaml` comment in b33083e.
- Plain DNS upstreams: the setup this replaced.
- StevenBlack plus OISD, or StevenBlack alone: the audit's other options; OISD alone was applied.
- Reason not recorded at the time for picking Cloudflare and Quad9 as the DoT upstreams.

## 📈 Consequences

- Good: queries leave the house only encrypted, never in plain text; the upstreams live in git.
- Good: one list with fewer false positives and less memory.
- Given up: if TLS to port 853 fails, resolution fails; Cloudflare and Quad9 see every query.
- Given up: OISD lets a few Google ad hosts through (`ad.doubleclick.net`, `adservice.google.com`);
  adding StevenBlack back blocks them.
- The list lives in Pi-hole's gravity database, outside the chart: re-apply it after a config wipe.
- The audit notes that a second tailnet nameserver such as `1.1.1.1` bypasses the filtering.

## 🔗 References

- `chart/templates/pihole.yaml`, `chart/values.yaml` (`apps.pihole`)
- `docs/host-config.md` (App settings outside the chart), `docs/app-config/pihole/`
- `docs/settings-audit-2026-11-25.md` (`pihole-unbound`, `pihole-adlist-oisd`, `ts-console-dns`)
- Commits: 17d9d1e, b33083e, 0cf8f89
