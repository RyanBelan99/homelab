# 🔍 0017. Audit every non-default setting with two independent reviewers

- **Status:** Accepted (2026-11-27)
- **Date:** 2026-11-27 (0cf8f89)

## 🧭 Context

- By late November 2026 the cluster carried many settings changed from their defaults: chart values
  and templates, host scripts, the Tailscale policy, and app settings that live outside the chart
  (`docs/host-config.md`, `docs/app-config/`).
- Some had stale reasons, for example Keycloak's "Full scope allowed = off" to fit a 4 KB cookie
  after sessions had moved to Redis (`kc-full-scope`). Others had no recorded reason at all, or were
  drift left by old `kubectl apply` runs.
- The audit ran on 2026-11-25, the day of the Cilium cutover, and landed with it in 0cf8f89.

## ✅ Decision

- A read-only audit lists every setting changed from its default (313) and has two independent
  agents (Sonnet) judge each one: keep, simplify, revert or unsure. Judge A's reason and a simpler
  alternative are recorded.
- Result in `docs/settings-audit-2026-11-25.md`: 278 agreed (239 keep), 35 disagreed, 0 missing.
- Most agreed revert and simplify verdicts are applied. Not applied, or applied only in part:
  `jf-task-triggers` (handled by moving the Live TV sync to a plugin,
  [0013](0013-livetv-automap-plugin.md)), `cilium-hubble` (relay and UI kept and given a route),
  `kc-session-lifetime` (the import sets the limits instead), `crowdsec-lapi-placement`
  (storageClassName kept), `storage-mediaoverflow` and part of `dispatcharr-env-misc`.
- Disagreements are the owner's call, shown side by side. 14 were acted on, some in part (for
  example `image-latest`: Jellyfin pinned to 12.4, gluetun to v3.41.3); the rest are kept as they
  are.
- A companion audit checked every comment, README and doc against the code and the live cluster
  with one auditor and two verifiers: 100 confirmed fixes (0cf8f89).

## ⚖️ Alternatives considered

- One reviewer, or reviewing by hand. Reason not recorded at the time for choosing two independent
  reviewers; the doc records only the method and the counts.

## 📈 Consequences

- Good: every non-default setting now has a verdict on record, and agreement between two reviewers
  decided most changes without a human call.
- Good: redundant settings went (`revisionHistoryLimit` is gone from every template, default env
  vars and flags), stale rows left `docs/host-config.md`, and drift was removed live.
- Given up: the doc is a dated snapshot. Its line numbers and some "Now" values predate the cutover
  (the `cilium-off` row still reads `enabled: false`), and its "every agreed revert/simplify" line
  overstates what was applied.
- Reviewers can be wrong or rely on memory (judge A on `jf-encoder-preset`: "As I recall"), so
  disagreements and unsure rows need a person.
- Not every agreed verdict maps cleanly to the commit: `storage-mediaoverflow` was agreed simplify,
  yet `storage.mediaOverflow` ships in 0cf8f89, disabled.

## 🔗 References

- `docs/settings-audit-2026-11-25.md`, `docs/host-config.md`, `docs/app-config/`
- Commits: 0cf8f89 (audit applied, docs and comments audit)
