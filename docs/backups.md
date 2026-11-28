# 💾 Backups

Nightly at 03:30 every node backs itself up with restic, encrypted, from the chart
([`backup.yaml`](../chart/templates/backup.yaml), `apps.backup` in values).

| Source | Backed up | To |
|---|---|---|
| server | k3s datastore, token and TLS (`/var/lib/rancher/k3s/server`), local-path volumes (Pi-hole, Traefik's certificates, CrowdSec), `/etc/rancher`, `/mnt/config` | `usb` (the stick in the server) and `worker` (`/mnt/config/backup-repo` on the worker) |
| worker | `/mnt/config`: every app's settings and databases, Keycloak and Dispatcharr as `pg_dump`s | `usb` |

Not backed up: media, Jellyfin's metadata, cache and transcodes, Prometheus history, *arr
`MediaCover` and logs (all re-download or regenerate).

How it fits together, all in the `backup` namespace:

- 🗄️ **Repositories:** a restic REST server per disk (`backup-usb`, `backup-worker`), append-only:
  a backup job can add snapshots but not delete them, and each node's REST user sees only its
  own repository. Only cluster pods in `backup` can reach them.
- 🌙 **Nightly jobs** (`backup-<node>`): copy every live SQLite database with SQLite's online
  backup into `/var/backups/homelab` (same owner and mode as the original), `pg_dump` each
  database listed in `sources.worker.postgres`, then one snapshot per repository. Snapshot
  paths are the host's own. A missing or incomplete dump fails the job.
- 🧹 **Maintenance** (`backup-maintain-<repo>`, 05:30, on the disk's node): retention (7 daily,
  5 weekly, 12 monthly), `restic check` (Sundays re-read a tenth of the data), and a failure
  when the disk is under 15% free.
- 🚨 **Alerts:** *Backup failed* (any backup or maintenance job, until the next run) and
  *Backup stale* (a job without a success for 36 hours), from kube-state-metrics.
- 🔐 One password encrypts every repository, and the worker's pods hold it, so whoever controls
  the worker can also read the server's backup there (which holds the cluster's secrets).
- 🏠 Both copies are in the house. A fire or theft takes them all: an off-site copy is still to do.

## 🔑 Keep this off the cluster

`secrets.backup.resticPassword` in `secrets/secrets.yaml` encrypts every repository. The
cluster's own backup is encrypted with it, so keep a copy in your password manager: without it
no backup can be read.

## 🔌 Stick setup (once)

The chart mounts the ext4 filesystem labeled `homelab-backup` (the kubelet never formats one).
On the server, find the stick by its stable name (TRAN `usb`, its size and model, nothing mounted):

```bash
lsblk -o NAME,TRAN,SIZE,FSTYPE,LABEL,MODEL,MOUNTPOINTS
ls -l /dev/disk/by-id/usb-*
```

Set `DISK` to its `/dev/disk/by-id/usb-...` name (the one without `-part`). This refuses the disk
the system runs from, then erases the stick:

```bash
DISK=/dev/disk/by-id/usb-CHANGE_ME
ROOT=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
[ "$(basename "$(readlink -f "$DISK")")" != "$ROOT" ] && sudo wipefs -a "$DISK" && echo ',,L' | sudo sfdisk --label gpt "$DISK" && sudo udevadm settle && sudo mkfs.ext4 -L homelab-backup "$DISK-part1"
```

## ▶️ Run now, check

```bash
kubectl -n backup create job --from=cronjob/backup-centralbook backup-now-centralbook
kubectl -n backup wait --for=condition=complete --timeout=4h job/backup-now-centralbook
kubectl -n backup logs job/backup-now-centralbook --all-containers
```

"repository is already locked" after a killed run clears on its own: the 05:30 maintenance
removes locks nobody refreshed for 30 minutes.

## ♻️ Restore

Each node has a restore toolbox: restic with that node's backed-up folders mounted read-write
at their own paths, and `$REPO_usb` (and on the server `$REPO_worker`) set.

```bash
kubectl -n backup patch cronjob backup-centralbook -p '{"spec":{"suspend":true}}'
kubectl -n backup scale deploy/backup-toolbox-centralbook --replicas=1
kubectl -n backup exec -it deploy/backup-toolbox-centralbook -- sh
export RESTIC_REPOSITORY="$REPO_usb"   # keeps the REST password off the command line
restic snapshots
```

Suspending the node's nightly job keeps it from snapshotting the broken state while you work.
Pick the snapshot from before the damage by its ID (`latest` is last night's, which may already
be broken). A `helm upgrade` resets the toolbox to 0 and the apps to 1, so hold upgrades until
you're done. Afterwards: toolbox back to 0, and `"suspend":false`.

**One app** (say Radarr, on the worker). Stop it, restore its folder and the database copy, put
the copy in place, start it:

```bash
kubectl -n media scale deploy/radarr --replicas=0
# in the toolbox:
restic restore <snapshot-id> --target / --include /mnt/config/radarr --include /var/backups/homelab/sqlite/mnt/config/radarr
rm -f /mnt/config/radarr/radarr.db-wal /mnt/config/radarr/radarr.db-shm
cp -a /var/backups/homelab/sqlite/mnt/config/radarr/. /mnt/config/radarr/
# back outside:
kubectl -n media scale deploy/radarr --replicas=1
```

The toolbox's `/var/backups/homelab` is its own scratch folder, gone when it stops. The copies
keep the original owner and mode; on the worker (SELinux) they land in `/mnt/config`'s
labeled tree.

**A Postgres database** (Keycloak or Dispatcharr). The dumps drop and recreate every object,
so they load over what the app made on a fresh start. Restore the dump in the worker's toolbox
(`--include /var/backups/homelab/postgres`), copy it out with `kubectl cp`, then:

```bash
gunzip -c auth-keycloak.sql.gz | kubectl -n auth exec -i deploy/keycloak -c postgres -- sh -c 'psql -v ON_ERROR_STOP=1 --single-transaction -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
kubectl -n auth rollout restart deploy/keycloak
```

Dispatcharr: `media-dispatcharr.sql.gz`, `-n media deploy/dispatcharr -c db`.

**Worker rebuild:** run `worker.sh`, suspend `backup-centralbook`, deploy the chart, scale the
worker's apps to 0, and in the worker's toolbox:

```bash
restic restore <snapshot-id> --target / --include /mnt/config --include /var/backups/homelab
find /mnt/config -name '*-wal' -o -name '*-shm' | xargs -r rm -f
cp -a /var/backups/homelab/sqlite/. /
# excluded from backups, but their volumes need the folders:
mkdir -p /mnt/config/keycloak/postgres /mnt/config/dispatcharr/postgres /mnt/config/jellyfin/cache /mnt/config/observability/prometheus
```

Scale the apps up, load the Postgres dumps as above, then un-suspend the job.

**Server rebuild:** the toolbox needs a running cluster, so a dead server is restored with
restic on the host. The backup holds no Tailscale state or SSH host keys: put `/var/lib/tailscale`
back before the last `server.sh` ([pi-ubuntu-move.md](pi-ubuntu-move.md) steps 1 and 5), or delete
the old `centralpi` in the Tailscale admin console first, or it joins as `centralpi-1`. Install restic, then read the server's snapshot straight from the stick
(the repository is the folder; the password is the one you saved):

```bash
sudo STOP_BEFORE_K3S=1 scripts/server.sh   # wait for "== host ready", then Ctrl-C (the job keeps running)
sudo apt-get install -y restic
sudo mkdir -p /media/backup && sudo mount -o ro LABEL=homelab-backup /media/backup
sudo restic -r /media/backup/centralpi snapshots --no-lock   # read-only mount: no lock
sudo restic -r /media/backup/centralpi restore --no-lock <snapshot-id> --target / --include /var/lib/rancher/k3s --include /etc/rancher --include /mnt/config --include /var/backups/homelab
sudo rm -f /var/lib/rancher/k3s/server/db/state.db-wal /var/lib/rancher/k3s/server/db/state.db-shm
sudo cp -a /var/backups/homelab/sqlite/. /
sudo umount /media/backup
sudo scripts/server.sh
```

If the stick is gone too, use the worker's copy: on the worker, `sudo dnf install -y restic`, then
`sudo restic -r /mnt/config/backup-repo/centralpi restore <snapshot-id> --target /var/tmp/centralpi-restore
--include /var/lib/rancher/k3s --include /etc/rancher --include /mnt/config --include /var/backups/homelab`
(not `/tmp`: on Fedora it is RAM), copy that tree to the Pi as root (`rsync -aHAX --numeric-ids`), and go
on from the `rm -f` line there. Never restore it with `--target /` on the worker.

## 🧪 Restore drill

Twice a year, restore one app into a scratch folder (`--target /tmp/drill` in a toolbox) and
open its database. The nightly checks prove the repository is sound; only a drill proves the steps.
