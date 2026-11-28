# 🛡️ 0010. CrowdSec bouncer only on the public names, fail-open, Telegram per ban

- **Status:** Accepted (2026-11-18)
- **Date:** 2026-11-18 (1cc0594); Telegram per ban since 2026-11-19 (94db686)

## 🧭 Context

- 1cc0594 made Jellyfin and Seerr public on `<publicDomain>` through the router's TCP 443 forward
  to Traefik, replacing Tailscale Funnel ([0002](0002-tailscale-admin-access.md)). These public
  routes are the only part of the cluster reachable from the internet.
- LAN and tailnet routes run on Traefik's `web` entrypoint; the public names on `websecure`.

## ✅ Decision

- CrowdSec from its Helm chart (0.24.3, via k3s's helm-controller): LAPI on the server, an agent per
  node reading Traefik's JSON access log and Jellyfin's and Seerr's failed sign-ins, plus a local
  parser for Seerr v3's "Failed sign-in attempt" lines.
- Traefik's bouncer plugin (v1.8.2) as middleware `crowdsec`, first on every public route only
  (`public.yaml`), in stream mode with a 60 s sync. The `web` routes have no bouncer.
- `apps.crowdsec.trusted` (home LAN, pods, the tailnet's 100.64.0.0/10) is never checked or banned:
  a CrowdSec whitelist plus the bouncer's `clientTrustedIPs`.
- Fail-open: `updateMaxFailure: -1` keeps serving with the last ban list when LAPI is unreachable.
- Each ban CrowdSec decides itself sends one plain-text Telegram message (IP, country, network,
  scenario); a 30 s burst shares one message, at most 15 alerts. Community blocklist entries don't.

## ⚖️ Alternatives considered

- Fail-closed (`updateMaxFailure: N`, block every public request after N missed syncs) is
  documented in `values.yaml`. Reason not recorded at the time for choosing fail-open over it.
- Bouncing the LAN and tailnet routes too: not recorded as considered.

## 📈 Consequences

- Good: a false positive can't lock out home or tailnet use; a LAPI outage doesn't take the public
  names down.
- Good: every local ban shows up in Telegram, and LAPI shares attacker IPs with the free
  community blocklist.
- Given up: while LAPI is down, new bans are not enforced.
- Given up: Traefik downloads the plugin from GitHub at start; if that fails the public names
  return 404 until Traefik restarts.
- Upkeep: rebooted agents can't re-register (helm-charts#252), so a watchdog CronJob replaces them;
  on Ubuntu 26.04 agents need `kernel.apparmor_restrict_unprivileged_unconfined = 0`; Homepage's
  `homepage` machine must be re-registered after a fresh CrowdSec install.

## 🔗 References

- `chart/templates/crowdsec.yaml`, `chart/templates/public.yaml`, `chart/templates/traefik.yaml`
- `chart/values.yaml` (`apps.crowdsec`), `docs/host-config.md` (CrowdSec, Public HTTPS)
- Commits: 1cc0594, 4b32c7b, 94db686
