# 💾 0008. restic to append-only REST server repositories, two copies, separate maintenance

- **Status:** Accepted (2026-11-23)
- **Date:** 2026-11-23 (e40d332)

## 🧭 Context

- App state lives on the nodes in `paths.config` and the server's k3s datastore, not in git, and
  several apps hold live SQLite or Postgres databases that a plain file copy can catch mid-write.
- e40d332 says `backup.yaml` "replaces the host-script design". No earlier backup tooling appears in
  git history, so the old design and its problems are not recorded in the repo.
- Reason not recorded at the time for choosing restic and rest-server over other tools.

## ✅ Decision

- restic (`restic/restic:0.19.1`), every repository encrypted with one password,
  `secrets.backup.resticPassword`, which is also kept off the cluster.
- Per disk a restic REST server (`restic/rest-server:0.14.0`) with `--append-only` and
  `--private-repos`: one REST user per source node, seeing only its own repository. Only pods in the
  `backup` namespace can reach the servers (network policy).
- Two repositories: `usb`, the ext4 stick labeled `homelab-backup` in the server (mounted by the
  kubelet, never formatted), and `worker`, `/mnt/config/backup-repo` on the worker. The server
  snapshots to both, "so the server's own state also lives off the server"; the worker to `usb`.
- Nightly at 03:30 per node: SQLite online-backup copies, `pg_dump` of Keycloak and Dispatcharr
  through `kubectl exec` (an incomplete dump fails the job), then one snapshot per repository.
- A separate `backup-maintain-<repo>` job at 05:30 on the disk's node opens the repository folder
  directly: clears stale locks, `forget --prune` (7 daily, 5 weekly, 12 monthly), `check` (Sundays
  read 10% of the data), fails under 15% free. It alone can delete.

## ⚖️ Alternatives considered

- The host-script design that this replaced; nothing else is recorded.

## 📈 Consequences

- Good: a backup job, or whoever controls one, can add snapshots but not delete them.
- Good: failures alert (*Backup failed*, *Backup stale* after 36 h); restore toolboxes per node.
- Given up: one password, held by the worker's pods, so whoever controls the worker can read the
  server's backup there, which holds the cluster's secrets.
- Given up: both copies are in the house; an off-site copy is still to do. Worker data has one backup
  copy (`usb`) besides its live disk.
- Given up: a dead server is restored with restic on the host (the toolbox needs a running cluster),
  and the backup holds no Tailscale state or SSH host keys.
- Not backed up: media, Jellyfin metadata and cache, Prometheus history, *arr covers and logs.

## 🔗 References

- `chart/templates/backup.yaml`, `chart/values.yaml` (`apps.backup`), `docs/backups.md`
- `chart/templates/networkpolicies.yaml` (backup-servers), `docs/pi-ubuntu-move.md`
- Commit: e40d332
