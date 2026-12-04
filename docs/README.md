# 📚 Docs index

I group the docs by what you came to do. Each entry says what the doc covers
and when to read it. If you are new here, start at the top.

<a id="start-here"></a>

## 🚀 Start here

*   [`../README.md`](../README.md): the hardware, apps, architecture, security
    and backup summaries, tradeoffs, lessons learned, cluster setup, and
    repository layout. Read it first.

<a id="how-to"></a>

## 🛠️ How-to

*   [`backups.md`](backups.md): what the backups cover, the stick setup,
    running a backup now, and restoring an app, a database, or a whole node.
    Read it before a restore or the twice-yearly restore drill.

<a id="reference"></a>

## 📖 Reference

*   [`host-config.md`](host-config.md): everything outside Kubernetes, such as
    the host scripts, the Tailscale administrator console, public HTTPS,
    CrowdSec, Keycloak, and kubectl, plus the app settings the chart doesn't
    manage. Read it when you change a host or an app's own settings.
*   [`security.md`](security.md): who can reach what, the defense layers,
    secret handling, and known limitations. Read it before you expose an app
    or change access.
*   [`app-config/`](app-config/README.md): redacted snapshots of app config
    files. Read them after you wipe an app's config, to compare and copy
    settings back.
*   [`tailscale-policy.hujson`](tailscale-policy.hujson): the tailnet access
    policy that you paste into the administrator console. Read it when you add
    an app's Tailscale Service or change who gets what.
*   [`../chart/values.yaml`](../chart/values.yaml): the central config for
    nodes, network, paths, and every app. Read it before any change to the
    cluster.
