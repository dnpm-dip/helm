# PrivateAIM/helm

Repo: https://github.com/PrivateAIM/helm. Local checkout:
`/opt/projects/privateaim/helm` (`charts/flame-hub`, `charts/flame-node`,
`charts/third-party`). The one production umbrella chart that already
embeds Authup as a subchart - `flame-hub`'s pattern is this chart's closest
working precedent for exactly the two hardest problems `authup/helm`
doesn't solve for a parent chart: sharing one generated credential with a
subchart, and keeping release-please working when a chart package can't
produce a real GitHub release.

## Release-please linked-versions fix (verified, `release-please-config.json`)

```json
{
  "release-type": "simple",
  "packages": {
    ".": { "component": "root" },
    "charts/flame-hub": { "component": "flame-hub", "release-type": "helm", "skip-github-release": true },
    "charts/flame-node": { "component": "flame-node", "release-type": "helm", "skip-github-release": true }
  },
  "plugins": [{ "type": "linked-versions", "groupName": "global", "components": ["root", "flame-hub", "flame-node"] }]
}
```

This is the exact shape this chart's own `release-please-config.json` uses
(component `dnpm-dip` in place of `flame-hub`/`flame-node`, one chart
instead of two). The root `.` package (`release-type: simple`, version file
`version.txt`) exists **only** to produce a real GitHub release so
`releases_created` fires honestly - see `DESIGN.md` §4.1 and
`.agents/conventions.md` for why a lone `skip-github-release` chart package
deadlocks release-please's own PR bookkeeping after its first release.

## Shared credential pattern (verified, `charts/flame-hub/values.yaml`)

`flame-hub` renders one `flame-hub-auth` Secret
(`credentials-secret.yaml`) with lookup-reuse-generate semantics, seeded by
two chart-level values kept **outside** `authup.auth` (`flameHub.authupAdminPassword`
/ `flameHub.authupClientSecret`, both `""` = auto-generate) and hands it to
the Authup subchart via:

```yaml
authup:
  auth:
    existingSecret: "flame-hub-auth"
  server:
    ...
    secretKeys:
      adminPasswordKey: "authup-admin-password"
      systemClientSecretKey: "authup-client-secret"
```

This chart's `secret.yaml` / `_secrets.tpl` / `auth.*` values are the same
pattern with authup/helm's own default key names (`admin-password`,
`system-client-secret`) instead of flame-hub's `authup-`-prefixed ones - see
`architecture.md` rules 7-8. The comment flame-hub carries on this pattern
("existingSecret cannot be templated, unfortunately") is exactly why this
chart's own version of every name-ish value (`dnpm.tplvalues.render`) is
tpl-rendered - `authup/helm`'s `existingSecret` fields being
tpl-renderable removes the need for flame-hub's own hardcoded-names
workaround table.

## Cross-chart global wiring (verified, `charts/flame-hub/values.yaml` around `global.flameHub`)

flame-hub keeps its Authup routing (public URL, ingress hostname,
PostgreSQL coordinates) under `global.flameHub.*`, read back inside the
Authup subchart's own context via `tpl` - precisely the mechanism this
chart's `global.dnpm.*` + `authup.server.publicUrl` /
`authup.server.trustedOrigins` / `authup.server.ingress.hostname` (all
single-quoted Go template strings evaluated in the subchart's context)
reproduce. Confirms `architecture.md` rule 9 is not a novel technique: it's
the one already proven in production by `flame-hub`.

## `charts/third-party` - the predecessor standalone Authup chart (negative precedent)

Deploys Authup server-core only, hardcoded resource names, `authup/authup:latest`
+ `pullPolicy: Always`, a `start123` default secret, a busybox `nc` wait
initContainer, no escape hatches. This is the chart `authup/helm` itself was
written to replace (see `authup/helm`'s own
`.agents/references/privateaim-helm.md` for the detailed piece-by-piece
mapping) - not directly relevant to this chart's own work, since this repo
depends on the finished `authup/helm` rather than re-solving the same
problem, but worth knowing the lineage if a `dnpm-dip`-side Authup
regression ever needs historical context.

## Not yet cross-checked against this repo

`flame-node`'s worker/PVC pattern
(`charts/flame-hub/templates/server-core-worker/pvc.yaml`) was not compared
against this chart's own `backend/pvc.yaml` in detail - both solve "one
ReadWriteOnce PVC per stateful workload," but `flame-node`'s shape wasn't
read closely when `backend/pvc.yaml` was written (Task 8; see
`.superpowers/sdd/001-initial-chart/task-8-report.md`). Worth a look if a
portal/broker-proxy persistence need ever comes up.
