# 📚 Docs index

Grouped by what you came to do. Start at the top if you are new here.

## 🚀 Getting started

- [`../README.md`](../README.md): the hardware, apps, traffic, security, backups, notable
  tradeoffs, setup, and operations. Read first.

## 🛠️ How-to

- [`backups.md`](backups.md): what is backed up, stick setup, running a backup now, and restoring
  an app, a database or a whole node. Read before a restore or the twice-yearly drill.

## 📖 Reference

- [`host-config.md`](host-config.md): everything outside Kubernetes (host scripts, Tailscale
  console, public HTTPS, CrowdSec, Keycloak, kubectl) and the app settings the chart doesn't manage.
  Read when touching a host or an app's own settings.
- [`security.md`](security.md): who can reach what, the defence layers, secret handling and known
  limitations. Read before exposing an app or changing access.
- [`app-config/`](app-config/README.md): redacted snapshots of app config files. Read after wiping
  an app's config, to compare and copy settings back.
- [`tailscale-policy.hujson`](tailscale-policy.hujson): the tailnet access policy, pasted into the
  admin console. Read when adding an app's Tailscale Service or changing who gets what.
- [`../chart/values.yaml`](../chart/values.yaml): central config for nodes, network, paths and
  every app. Read before any change to the cluster.
