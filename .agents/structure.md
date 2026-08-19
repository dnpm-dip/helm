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
├── CONTRIBUTING.md
├── LICENSE                      # MIT
├── README.md                    # repo-level: install one-liners, links to the chart README and DESIGN.md
├── .github/
│   ├── configs/{ct.yaml, lintconf.yaml}
│   └── workflows/{lint-test.yaml, release.yaml}
└── charts/dnpm-dip/
    ├── Chart.yaml                # version owned by release-please; appVersion tracks the api-gateway release;
    │                              # one dependency (authup, oci://ghcr.io/authup/helm, condition: authup.enabled)
    ├── Chart.lock + charts/authup-*.tgz   # vendored Authup subchart (fetched by `make deps`, gitignored .tgz)
    ├── values.yaml                # single source: "# --" helm-docs comments + "# @schema" blocks
    ├── values.schema.json         # GENERATED (dadav/helm-schema)
    ├── README.md                  # GENERATED (helm-docs) from README.md.gotmpl + values.yaml comments
    ├── README.md.gotmpl           # helm-docs template: install one-liners, URL derivation, sub-API table, GitOps caveat
    ├── BREAKING.md                # value-migration ledger for the 0.x line
    ├── ci/                        # ct install scenario matrix, one install per *-values.yaml file
    │   ├── default-values.yaml, broker-values.yaml, peer2peer-values.yaml,
    │   │   headless-values.yaml, external-authup-values.yaml
    │   └── manifests/             # fixtures pre-applied before ct install
    └── templates/
        ├── _helpers.tpl           # names, labels, images, tplvalues, affinity, securityContext, storage class
        ├── _secrets.tpl           # lookup-or-generate raw secret values + the shared auth Secret's name
        ├── _urls.tpl              # publicUrl/apiUrl/portalUrl/authup-url derivation + scheme asserts
        ├── _authup.tpl            # Authup subchart wiring: enabled?, in-cluster URL, client id/secret lookup
        ├── _backend-env.tpl       # backend configEnv map, secretEnv list, config/data volumes + volumeMounts
        ├── _portal-env.tpl        # portal configEnv map: browser-facing vs. SSR API/Authup URL split
        ├── _broker-proxy.tpl      # broker proxy nginx config helpers
        ├── _ingress.tpl           # shared Ingress + HTTPRoute renderers (backend and portal call them)
        ├── validations.yaml       # render-nothing fail-fast guards (cross-field rules)
        ├── secret.yaml            # chart-owned shared auth Secret (Authup admin password, system client secret, Play application secret)
        ├── serviceaccount.yaml    # one SA shared by every workload
        ├── extra-list.yaml        # extraDeploy passthrough
        ├── NOTES.txt              # computed URLs, credential retrieval, sub-API exposure summary
        ├── backend/               # api-gateway: deployment, service, pvc, pdb, networkpolicy, ingress,
        │                          # ingress-peer2peer, ingress-etl, httproute,
        │                          # configmap-config (config.xml/production.conf/logback.xml, + dnpm.xmlEscape),
        │                          # configmap-env
        ├── portal/                # clinician UI: deployment, service, hpa, pdb, networkpolicy, ingress,
        │                          # httproute, configmap-env
        ├── broker-proxy/          # outbound mTLS forward proxy: deployment, service, pdb, configmap, secret
        └── polling/               # HttpPollingModule: deployment, configmap
```

## One chart, one node

`charts/dnpm-dip` installs a complete DNPM:DIP site as a unit: the backend,
an optional portal, an optional broker forward proxy, an optional polling
module, and a conditional Authup dependency for the IdP. A site's components
are configured almost entirely from each other's URLs (see
`architecture.md`'s URL-derivation invariant), so this chart does not split
them across separate charts the way it might for an unrelated set of
services - splitting would export that wiring to the operator. `DESIGN.md`
§2 leaves room for a future `charts/central-data-node` (a separate JVM
workload with its own deployment repo, `/opt/projects/dnpm/central-data-node`)
once this chart's own `charts/` layout has more than one entry.

## Per-component template directories

Each workload gets its own `templates/<component>/` directory with a
near-duplicate Deployment/Service/PDB/NetworkPolicy skeleton, mirroring
`authup/helm`'s `server/` / `admin-console/` split. This duplication is
deliberate: the DRY role-loop is a known dead end (authentik built it and
reverted it, their PR #163). `portal/`, `broker-proxy/` and `polling/`
follow the same skeleton `backend/` establishes, not a shared loop; a
future workload addition does the same.

Only the backend is stateful (`/dnpm_data` on a ReadWriteOnce
PersistentVolumeClaim, `strategy: Recreate` hardcoded in `deployment.yaml`,
`backend.replicaCount` hard-capped at 1 by `validations.yaml`). Every other
workload scales freely.

## Built-in backing services

Unlike `authup/helm` (which vendors minimal PostgreSQL/MySQL/Valkey
StatefulSets), this chart has no first-party backing-service workloads of
its own: the backend keeps its state on its own PVC, and the only stateful
dependency is Authup, which brings its own optional built-in PostgreSQL as
part of the subchart. There is no built-in database or cache to vendor here.

## Cross-chart values

`global.dnpm.*` is the only channel this chart and the Authup subchart share
(Helm only propagates `global` into a subchart's own render context - see
`architecture.md` rule 9). It carries the one hostname
(`global.dnpm.hostname` / `global.dnpm.tls`) every route derives from, plus
the shared auth Secret's name (`global.dnpm.auth.secretName`).
`global.defaultStorageClass` (not `global.dnpm.defaultStorageClass`) is
named to match Authup's own `global.defaultStorageClass` key, so setting it
once applies to both this chart's backend PVC and Authup's built-in
PostgreSQL PVC.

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
