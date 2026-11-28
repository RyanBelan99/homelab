# 📺 0013. Live TV channels by Dispatcharr's Automap Channelarr plugin

- **Status:** Accepted (2026-11-27). Supersedes the custom `sync.py` channel sync added in 7d91bfa
  (2026-11-09).
- **Date:** 2026-11-27 (0cf8f89)

## 🧭 Context

- Jellyfin's Live TV gets free Pluto TV and Samsung TV Plus channels through Dispatcharr. Since
  7d91bfa a daily `livetv-playlists` CronJob ran two steps: `fastlist.py` wrote one M3U per service
  into Dispatcharr's watched folder, then `sync.py` (187 lines) drove Dispatcharr's API.
- `sync.py` refreshed both M3U sources, created the two guide sources, kept a `Streamlink HLS`
  stream profile and the Network Access setting, merged channels with the same name into one
  channel with failover, numbered them (Samsung offset by 10000), and deleted stale ones. It needed
  a Dispatcharr API key in a chart Secret (`dispatcharr-api`).
- The 2026-11-25 settings audit flagged the job's settings (`livetv-playlists-cron`) and Jellyfin's
  Live TV task triggers (`jf-task-triggers`). When the audit was applied, the channel sync moved to
  a Dispatcharr plugin instead (`docs/settings-audit-2026-11-25.md`, line 5).

## ✅ Decision

- The CronJob only builds the two playlists. `fastlist.py` now puts every channel of a service in
  one group (`Pluto TV`, `Samsung TV Plus`) and keeps the service's own channel numbers.
- Dispatcharr's Automap Channelarr plugin (from the Dispatcharr/Plugins catalog) makes the
  channels: rule `Pluto TV; Samsung TV Plus = 1 -> Free TV`, run automatically after each M3U
  refresh. It makes one channel per name with the other provider's stream as failover, keeps
  existing numbers, and numbers new channels in `Free TV` from 1.
- `sync.py`, its env vars and the `dispatcharr-api` Secret are deleted.
- What `sync.py` used to enforce (stream profile, Network Access, EPG sources) is now recorded as
  manual settings in `docs/host-config.md`.

## ⚖️ Alternatives considered

- Keep `sync.py`: custom code against Dispatcharr's API that needed an API key. Reason not recorded
  at the time; the commit and the audit record only the outcome ("sync.py and its API key Secret
  are gone").

## 📈 Consequences

- Good: the 187 lines of `sync.py` are gone, with one Secret and the job's API key. Channels are
  made inside Dispatcharr after each M3U refresh.
- Given up: the plugin rule, the default stream profile, Network Access and the EPG sources now
  live in Dispatcharr's database, not in git. They must be re-applied by hand after a config wipe
  (`docs/host-config.md`, "App settings outside the chart").
- Changed: numbering is the plugin's (existing numbers kept, new channels from 1 in `Free TV`), not
  the services' own numbers with Samsung offset by 10000.

## 🔗 References

- `chart/templates/livetv-playlists.yaml`, `chart/files/livetv/fastlist.py`
- `docs/host-config.md` (Dispatcharr rows), `docs/settings-audit-2026-11-25.md`
- Commits: 7d91bfa (Dispatcharr and `sync.py` added), 0cf8f89 (plugin takes over, `sync.py`
  removed)
