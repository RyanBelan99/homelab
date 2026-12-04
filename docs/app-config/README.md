# 📸 App config snapshots

This folder holds reference copies of the config files that keep settings the
chart doesn't manage. The snapshots come from the running apps on 2026-11-18.
Nothing applies these files automatically. For the intent of each setting, see
[App settings outside the chart][host-settings].

<a id="snapshots"></a>

## 🗂️ Snapshots

| App | File | Lives at (on the node) |
| --- | --- | --- |
| Jellyfin | `jellyfin/network.xml`, `system.xml`, `encoding.xml` | `/mnt/config/jellyfin/config/config/` |
| Radarr, Sonarr, Prowlarr | `<app>/config.xml` | `/mnt/config/<app>/` |
| Seerr | `seerr/settings.json` | `/mnt/config/seerr/` |
| SABnzbd | `sabnzbd/sabnzbd.ini` | `/mnt/config/sabnzbd/` |
| Pi-hole | `pihole/pihole.toml` | Pi-hole's `pihole-etc` volume on the server. The chart sets most of it through `FTLCONF_*` environment variables. |

<a id="redacted-values"></a>

## 🔒 Redacted values

The snapshots use these placeholders in place of secret or identifying values:

*   `REDACTED`: every API key, password and hash, token, notification key,
    and email, plus Jellyfin's server ID.
*   `<tailnet>` and `<publicDomain>`: the tailnet and public names.

<a id="restore-a-setting"></a>

## 🛠️ Restore a setting

Use the snapshots after a rebuild or a wiped config:

1.  Stop the app before you edit its file. Most apps rewrite the file on exit.
1.  Compare the snapshot with the live file at the path in
    [Snapshots](#snapshots).
1.  Copy the settings you need by hand.
1.  Fill in any [redacted values](#redacted-values) from
    `secrets/secrets.yaml` or from the app itself.
1.  Start the app again.

<a id="not-covered"></a>

## 🚫 Not covered

These settings and data aren't in this folder:

*   Keycloak users and Dispatcharr's settings: they live in each app's Postgres
    database.
*   App data: watch history, libraries, and queues.

[host-settings]: ../host-config.md#-app-settings-outside-the-chart
