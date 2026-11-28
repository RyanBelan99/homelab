# 📚 Docs index

Grouped by what you came to do. Start at the top if you are new here.

## 🚀 Getting started

- [`../README.md`](../README.md#-setup-walkthrough): the hardware, services, architecture, key
  decisions, security model, setup walkthrough and operations. Read first.

## 🛠️ How-to and runbooks

- [`backups.md`](backups.md): what is backed up, stick setup, running a backup now, and restoring
  an app, a database or a whole node. Read before a restore or the twice-yearly drill.
- [`pi-ubuntu-move.md`](pi-ubuntu-move.md): rebuild the server on Ubuntu from scratch or onto new
  boot media, with the traps that bit last time. Read before reflashing the Pi.
- [`cilium-cutover.md`](cilium-cutover.md): the flannel to Cilium runbook as run, and its
  rollback. Read before changing `cilium.*` or if the pod network breaks.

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

## 🧭 Decisions

- [`adr/README.md`](adr/README.md): architecture decision records. Read to learn why a choice was
  made before reversing it.

## 🕰️ History

- [`settings-audit-2026-11-25.md`](settings-audit-2026-11-25.md): the 2026-11-25 audit of every
  non-default setting and what was applied. Read when wondering whether a setting was already
  reviewed.
