# Project Structure

Standard chart-releaser / chart-testing repository shape: charts under
`charts/`, per-chart tooling, repo-level CI and release automation. Modeled
directly on `authup/helm` (see `.agents/references/authup-helm.md`).

```
dnpm-dip/helm
├── DESIGN.md                    # authoritative design record (read first)
├── Makefile                     # docs / schema / lint / template / coverage / deps; identical locally and in CI
├── version.txt                  # release-please's root-package version file (linked to the chart's own version)
├── release-please-config.json   # release-type: helm for charts/dnpm-dip, linked to a root "simple" package
├── .release-please-manifest.json
├── renovate.json                # helm-values + helmv3 + github-actions managers, conventional commits
├── scripts/check-values-coverage.py   # .Values.* path audit (see architecture.md)
├── .github/
│   ├── configs/{ct.yaml, lintconf.yaml}
│   └── workflows/{lint-test.yaml, release.yaml}
└── charts/dnpm-dip/
    ├── Chart.yaml               # version owned by release-please; appVersion tracks the api-gateway release
    ├── Chart.lock + charts/authup-*.tgz   # vendored Authup subchart (fetched by `make deps`)
    ├── values.yaml               # single source: "# --" helm-docs comments + "# @schema" blocks
    ├── values.schema.json        # GENERATED (dadav/helm-schema) - not yet generated in this repo
    ├── README.md                 # GENERATED (helm-docs) - not yet generated in this repo
    ├── ci/                       # ct install scenario matrix, one install per *-values.yaml (not built yet)
    └── templates/
        ├── _helpers.tpl          # names, labels, images, tplvalues, affinity, securityContext, storage class
        ├── _secrets.tpl          # lookup-or-generate raw secret values + the shared auth Secret's name
        ├── _urls.tpl             # publicUrl/apiUrl/portalUrl/authup-url derivation + scheme asserts
        ├── _authup.tpl           # Authup subchart wiring: enabled?, in-cluster URL, client id/secret lookup
        ├── _backend-env.tpl      # backend configEnv map, secretEnv list, config/data volumes + volumeMounts
        ├── validations.yaml      # render-nothing fail-fast guards (cross-field rules)
        ├── secret.yaml           # chart-owned shared auth Secret (Authup admin password, system client secret, Play application secret)
        ├── serviceaccount.yaml   # one SA shared by every workload
        ├── extra-list.yaml       # extraDeploy passthrough
        ├── NOTES.txt             # not built yet (Task 14 in the plan)
        └── backend/              # api-gateway: deployment, service, pvc, pdb, networkpolicy,
                                   # configmap-config (config.xml/production.conf/logback.xml),
                                   # configmap-env
        # portal/, broker-proxy/, polling/ template directories: not built yet
```

## One chart, one node

`charts/dnpm-dip` installs a complete DNPM:DIP site as a unit: backend, an
optional portal, an optional broker forward proxy, an optional polling
module, and a conditional Authup dependency for the IdP. A site's components
are configured almost entirely from each other's URLs (see
`architecture.md`'s URL-derivation invariant), so this chart does not split
them across separate charts the way it might for an unrelated set of
services - splitting would export that wiring to the operator.

## Per-component template directories

Each workload gets its own `templates/<component>/` directory with a
near-duplicate Deployment/Service/PDB/NetworkPolicy skeleton, mirroring
`authup/helm`'s `server/` / `ui/` split. This duplication is deliberate: the
DRY role-loop is a known dead end (authentik built it and reverted it, their
PR #163). A future portal/broker-proxy/polling addition follows the same
skeleton `backend/` already establishes, not a shared loop.

Only the backend is stateful (`/dnpm_data` on a ReadWriteOnce
PersistentVolumeClaim, `strategy: Recreate`, `replicaCount` hard-capped at 1
by `validations.yaml`). Every other workload is expected to scale freely
once built.

## Built-in backing services

Unlike `authup/helm` (which vendors minimal PostgreSQL/MySQL/Valkey
StatefulSets), this chart has no first-party backing-service workloads of
its own: the backend keeps its state on its own PVC, and the only external
dependency is Authup, which brings its own optional built-in PostgreSQL as
part of the subchart. There is no built-in database or cache to vendor here.

## Cross-chart values

`global.dnpm.*` is the only channel this chart and the Authup subchart share
(Helm only propagates `global` into a subchart's own render context). It
carries the one hostname (`global.dnpm.hostname` / `global.dnpm.tls`) every
route derives from, plus the shared auth Secret's name
(`global.dnpm.auth.secretName`). `global.defaultStorageClass` (not
`global.dnpm.defaultStorageClass`) is named to match Authup's own
`global.defaultStorageClass` key, so setting it once applies to both this
chart's backend PVC and Authup's built-in PostgreSQL PVC.

## Local working state (gitignored)

`.gitignore` excludes `.agents/plans/` and `.superpowers/` specifically (not
the rest of `.agents/`, which IS committed). `.superpowers/` holds the SDD
(spec-driven development) task briefs, per-task reports and review diffs
used to build this chart incrementally; `.agents/plans/` holds the phased
plan file(s) those tasks come from (see the Plans section of `AGENTS.md`).
Both are present in a working checkout but never part of the committed
history - treat them as a local scratchpad / paper trail, not a
deliverable, and check the working tree rather than `git show` to find
them.
