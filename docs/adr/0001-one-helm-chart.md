# 📦 0001. One Helm chart and one values file

- **Status:** Accepted (2026-11-09)
- **Date:** 2026-11-09 (a0c2a95, merged as 7917cab)

## 🧭 Context

Until 2026-11-09 the cluster was raw manifests under `apps/<svc>/`, applied folder by folder
with `kubectl apply -f`. Each folder had its own gitignored `10-secret.yaml` next to an
`.example`, and host setup was nine numbered scripts (`01-prep.sh` to `09-harden-centralbook.sh`).
Shared pieces such as the gluetun VPN sidecar (three pods) and Radarr/Sonarr were copy-pasted.

## ✅ Decision

- The whole cluster is one Helm release, `homelab`, from `chart/`.
- `chart/values.yaml` is the single config: network, nodes, paths and every app's node, image,
  route and dashboard tile. Routes, Homepage tiles and namespaces are generated from the app list.
- `secrets/secrets.yaml` (gitignored) is the single secrets file, templated by `secrets.example.yaml`.
- Deploy is one command, run by hand: `helm upgrade --install homelab chart -f secrets/secrets.yaml -n homelab --create-namespace`.
  Preview with `helm template ... --dry-run=server | kubectl diff -f -`.
- Host setup is two re-runnable scripts, `scripts/server.sh` and `scripts/worker.sh`.
- No GitOps controller: nothing in the repo reconciles the cluster from git.

## ⚖️ Alternatives considered

- Keep per-folder `kubectl apply`: replaced; the commit names copy-paste and scattered secrets as what changed.
- A GitOps controller (Flux, Argo CD): no record that one was evaluated. Reason not recorded at
  the time; the repo only shows the manual `helm upgrade` flow.

## 📈 Consequences

- Good: one place to change a node, IP, path, image or schedule; generated names stay consistent;
  the rendered output matched the live cluster field for field and the install adopted the running objects.
- Good: Helm generates and keeps passwords (Keycloak, client secrets) on first install.
- Given up: drift is only caught when someone runs `kubectl diff`; nothing applies a merged change by itself.
- Given up: one shared release, so maintenance windows hold every other `helm upgrade` (`docs/cilium-cutover.md` W0, `docs/pi-ubuntu-move.md` step 0).
- Leftovers from old `kubectl apply` field ownership can break upgrades ("may not specify more than
  1 volume type", stale fields Helm 4 leaves behind); `docs/host-config.md` has the JSON patch fix.
- `kubectl diff` can't show a removed container or volume; `helm upgrade --dry-run=server`
  validates those (`README.md` Deploy section at 0cf8f89).

## 🔗 References

- `README.md` (Setup walkthrough, step 5), `chart/Chart.yaml`, `chart/values.yaml`, `secrets.example.yaml`
- `docs/host-config.md` (Storage and network policies)
- Commits: 17d9d1e (first manifests), 6235219 (manifests era), a0c2a95 / 7917cab (the switch)
