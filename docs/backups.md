# 💾 Backups

Every node backs itself up with restic every night at 03:30, encrypted. The
chart runs it all from [`backup.yaml`](../chart/templates/backup.yaml), with
settings under `apps.backup` in [`values.yaml`](../chart/values.yaml). This
page covers what is backed up, the one-time setup, and how to restore an app, a
database, or a whole node.

<a id="what-is-backed-up"></a>

## 📦 What is backed up

| Source | Backed up | To |
| --- | --- | --- |
| server | k3s datastore, token and TLS (`/var/lib/rancher/k3s/server`), local-path volumes (`/var/lib/rancher/k3s/storage`: Pi-hole, Traefik's certificates, CrowdSec), `/etc/rancher`, `/mnt/config` | `usb` (the stick in the server) and `worker` (`/mnt/config/backup-repo` on the worker) |
| worker | `/mnt/config`: every app's settings and databases, Keycloak and Dispatcharr as `pg_dump`s | `usb` |

Not backed up, because it downloads again or regenerates (`exclude` in
`values.yaml`):

*   Media: it lives outside the backed-up paths.
*   Jellyfin's metadata, logs, cache and transcoding output:
    `/mnt/config/jellyfin/config/metadata`,
    `/mnt/config/jellyfin/config/log` and `/mnt/config/jellyfin/cache`.
*   Prometheus history: `/mnt/config/observability/prometheus`.
*   The *arr apps' `MediaCover`, and every app's `logs`, `logs.db*` and
    `Sentry` folders.
*   SABnzbd's downloads: `/mnt/config/sabnzbd/Downloads`.
*   Postgres data folders (`/mnt/config/*/postgres`): the nightly `pg_dump`
    covers them instead.
*   The worker's repository itself: `/mnt/config/backup-repo`.
*   Any folder marked as a cache with a `CACHEDIR.TAG` file
    (`--exclude-caches`).

<a id="how-it-works"></a>

## ⚙️ How it works

Everything runs in the `backup` namespace.

*   **Repositories:** a restic REST server per disk (`backup-usb`,
    `backup-worker`), append-only. A backup job can add snapshots but not
    delete them, and each node's REST user sees only its own repository. Only
    pods in the `backup` namespace can reach the servers.
*   **Nightly jobs** (`backup-<node>`): each job copies every live SQLite
    database with SQLite's online backup into `/var/backups/homelab`. Each
    copy keeps the owner and mode of the original. It then runs `pg_dump` for
    each database listed in `sources.worker.postgres`, and takes one snapshot
    per repository. Snapshot paths are the host's own, so a restore with
    `--target /` puts files back where they were. A missing or incomplete dump
    fails the job.
*   **Maintenance** (`backup-maintain-<repo>`, 05:30, on the disk's node):
    retention (7 daily, 5 weekly, 12 monthly), `restic check`, and a failure
    when the disk has less than 15% free. On Sundays the check also re-reads a
    tenth of the stored data. Only this job deletes snapshots.
*   **Alerts:** the _Backup failed_ alert fires for any failed backup or
    maintenance job, until the next run replaces it. The _Backup stale_ alert
    fires for a job without a success for 36 hours. Both read
    kube-state-metrics, so _Cluster metrics down_ warns you if they go quiet.
*   **One password:** it encrypts every repository, and the worker's pods hold
    it. Whoever controls the worker can also read the server's backup there,
    which holds the cluster's secrets.
*   **No off-site copy yet:** both copies are in the house. A fire or theft
    takes them all.

<a id="keep-the-password-off-the-cluster"></a>

## 🔑 Keep the password off the cluster

`secrets.backup.resticPassword` in `secrets/secrets.yaml` encrypts every
repository. The cluster's own backup is encrypted with it, so keep a copy in
your password manager. Without it, no backup can be read.

<a id="set-up-the-usb-stick"></a>

## 🔌 Set up the USB stick

You do this once. The chart mounts the ext4 file system labeled
`homelab-backup`, and the kubelet never formats one.

1.  On the server, find the stick by its stable name. Look for TRAN `usb`, its
    size and model, and nothing mounted:

    ```bash
    lsblk -o NAME,TRAN,SIZE,FSTYPE,LABEL,MODEL,MOUNTPOINTS
    ls -l /dev/disk/by-id/usb-*
    ```

1.  Set `DISK` to its `/dev/disk/by-id/usb-...` name, the one without
    `-part`. The command refuses the disk the system runs from, then erases
    the stick:

    ```bash
    DISK=/dev/disk/by-id/usb-CHANGE_ME
    ROOT=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
    [ "$(basename "$(readlink -f "$DISK")")" != "$ROOT" ] && sudo wipefs -a "$DISK" && echo ',,L' | sudo sfdisk --label gpt "$DISK" && sudo udevadm settle && sudo mkfs.ext4 -L homelab-backup "$DISK-part1"
    ```

<a id="run-a-backup-now"></a>

## ▶️ Run a backup now

Start a node's nightly job by hand, wait for it, and read its logs. This
example runs the worker's job; use `centralpi` for the server's:

```bash
kubectl -n backup create job --from=cronjob/backup-centralstation backup-now-centralstation
kubectl -n backup wait --for=condition=complete --timeout=4h job/backup-now-centralstation
kubectl -n backup logs job/backup-now-centralstation --all-containers
```

A killed run can leave the error "repository is already locked." It clears on
its own: the 05:30 maintenance removes locks that nobody refreshed for 30
minutes.

<a id="restore"></a>

## ♻️ Restore

Each node has a restore toolbox: restic with that node's backed-up folders
mounted read-write at their own paths, and `$REPO_usb` set. On the server,
`$REPO_worker` is set too.

### Open the restore toolbox

Suspend the node's nightly job, start its toolbox, and list the snapshots:

```bash
kubectl -n backup patch cronjob backup-centralstation -p '{"spec":{"suspend":true}}'
kubectl -n backup scale deploy/backup-toolbox-centralstation --replicas=1
kubectl -n backup exec -it deploy/backup-toolbox-centralstation -- sh
export RESTIC_REPOSITORY="$REPO_usb"   # keeps the REST password off the command line
restic snapshots
```

*   Suspending the nightly job keeps it from snapshotting the broken state
    while you work.
*   Pick the snapshot from before the damage by its ID. `latest` is last
    night's, which may already be broken.
*   A `helm upgrade` resets the toolbox to 0 replicas and the apps to 1, so
    hold upgrades until you're done.
*   When you finish, scale the toolbox back to 0 and set `"suspend":false` on
    the job.

The toolbox's `/var/backups/homelab` is its own scratch folder, gone when it
stops. The database copies keep the original owner and mode.

### Restore an app

This example restores Radarr, on the worker. Stop the app, restore its folder
and its database copy, put the copy in place, and start the app:

```bash
kubectl -n media scale deploy/radarr --replicas=0
# in the toolbox:
restic restore <snapshot-id> --target / --include /mnt/config/radarr --include /var/backups/homelab/sqlite/mnt/config/radarr
rm -f /mnt/config/radarr/radarr.db-wal /mnt/config/radarr/radarr.db-shm
cp -a /var/backups/homelab/sqlite/mnt/config/radarr/. /mnt/config/radarr/
# back outside:
kubectl -n media scale deploy/radarr --replicas=1
```

### Restore a database

This covers the Postgres databases of Keycloak and Dispatcharr. The dumps drop
and recreate every object, so they load over what the app made on a fresh
start.

1.  In the worker's toolbox, restore the dump with
    `--include /var/backups/homelab/postgres`.
1.  Copy it out of the toolbox with `kubectl cp`.
1.  Load it and restart the app. For Keycloak:

    ```bash
    gunzip -c auth-keycloak.sql.gz | kubectl -n auth exec -i deploy/keycloak -c postgres -- sh -c 'psql -v ON_ERROR_STOP=1 --single-transaction -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
    kubectl -n auth rollout restart deploy/keycloak
    ```

    For Dispatcharr, use `media-dispatcharr.sql.gz` and
    `-n media deploy/dispatcharr -c db`.

<a id="rebuild-a-whole-node"></a>

## 🏗️ Rebuild a whole node

### Rebuild the worker

If the new machine has a different name, first follow
[Replace the worker with a new machine](#replace-the-worker-with-a-new-machine).

1.  Run `scripts/worker.sh`, and then run `scripts/server.sh` again on the
    server.
1.  Deploy the chart. The apps wait, because their folders don't exist yet.
1.  Suspend `backup-centralstation`, as in
    [Open the restore toolbox](#open-the-restore-toolbox).
1.  Scale the worker's apps to 0.
1.  In the worker's toolbox, restore everything and put the database copies
    in place:

    ```bash
    restic restore <snapshot-id> --target / --include /mnt/config --include /var/backups/homelab
    find /mnt/config -name '*-wal' -o -name '*-shm' | xargs -r rm -f
    cp -a /var/backups/homelab/sqlite/. /
    # excluded from backups, but their volumes need the folders:
    mkdir -p /mnt/config/keycloak/postgres /mnt/config/dispatcharr/postgres /mnt/config/jellyfin/cache /mnt/config/observability/prometheus
    # these apps run as the administrator account, not root:
    chown 1000:1000 /mnt/config/dispatcharr/postgres /mnt/config/jellyfin/cache /mnt/config/observability/prometheus
    ```

1.  Scale the apps up.
1.  Load the Postgres dumps, as in
    [Restore a database](#restore-a-database).
1.  Un-suspend the job.

### Replace the worker with a new machine

Volumes and backups are tied to the node's name. Do this once, before you
deploy the chart with the new name in `nodes.worker.name`. The worker's apps
must be scaled to 0. These commands move the `centralbook` node to
`centralstation`.

1.  Copy the USB stick's `centralbook` folder to another disk. It may be the
    only copy of the old worker's data.
1.  Rename the old worker's repository, so that the new worker's REST user can
    read it. The command stops if the new name is already taken:

    ```bash
    kubectl -n backup exec deploy/backup-usb -- sh -c 'test -d /data/centralbook && test ! -e /data/centralstation && mv /data/centralbook /data/centralstation'
    ```

    The old snapshots stay listed under the host `centralbook`. The nightly
    maintenance prunes only the new host's snapshots, so it never deletes them.

1.  List the volumes pinned to the old node. A volume can't change its node, so
    the chart has to create them again:

    ```bash
    kubectl get pv -o json | jq -r '.items[] | select([.spec.nodeAffinity.required.nodeSelectorTerms[]?.matchExpressions[]?.values[]?] == ["centralbook"]) | [.metadata.name, .spec.claimRef.namespace, .spec.claimRef.name] | @tsv' | tee /tmp/old-volumes
    ```

1.  Check the list, and then delete those claims and volumes. This removes only
    Kubernetes objects, because every volume has the `Retain` policy:

    ```bash
    while read -r pv ns claim; do kubectl -n "$ns" delete pvc "$claim" && kubectl delete pv "$pv"; done < /tmp/old-volumes
    ```

1.  Remove the old node:

    ```bash
    kubectl delete node centralbook
    ```

1.  Go on with [Rebuild the worker](#rebuild-the-worker).

### Rebuild the server

The toolbox needs a running cluster, so you restore a dead server with restic
on the host.

The backup holds no Tailscale state or SSH host keys. Before the last
`server.sh` run, either put `/var/lib/tailscale` back, or delete the old
`centralpi` in the Tailscale administrator console first. Otherwise it joins as
`centralpi-1`.

Install restic, then read the server's snapshot straight from the stick. The
repository is the folder, and the password is the one you saved:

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

### Rebuild the server without the stick

If the stick is gone too, use the worker's copy:

1.  On the worker, install restic with `sudo apt-get install -y restic`.
1.  Restore the server's snapshot into `/var/tmp`, not `/tmp`, which is RAM on
    Ubuntu:

    ```bash
    sudo restic -r /mnt/config/backup-repo/centralpi restore <snapshot-id> --target /var/tmp/centralpi-restore --include /var/lib/rancher/k3s --include /etc/rancher --include /mnt/config --include /var/backups/homelab
    ```

1.  Copy that tree to the Pi as root with `rsync -aHAX --numeric-ids`.
1.  Go on from the `rm -f` line in
    [Rebuild the server](#rebuild-the-server).

Never restore it with `--target /` on the worker.

<a id="restore-drill"></a>

## 🧪 Restore drill

Twice a year, restore one app into a scratch folder (`--target /tmp/drill` in a
toolbox) and open its database. The nightly checks prove the repository is
sound; only a drill proves the steps.
