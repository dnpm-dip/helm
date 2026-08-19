# PrivateAIM/helm

Repo: https://github.com/PrivateAIM/helm. Local checkout:
`/opt/projects/privateaim/helm` (`charts/flame-hub`, `charts/flame-node`,
`charts/third-party`) - READ-ONLY. The one production umbrella chart that
already embeds Authup as a subchart: `flame-hub`'s pattern is this chart's
closest working precedent for the two hardest problems `authup/helm` itself
doesn't solve for a parent chart - sharing one generated credential with a
subchart, and keeping release-please working when a chart package can never
produce a real GitHub release.

## Shared credential pattern (verified, `charts/flame-hub/values.yaml` and templates)

`flame-hub` renders one `flame-hub-auth` Secret (`credentials-secret.yaml`)
with lookup-reuse-generate semantics and `helm.sh/resource-policy: keep`,
seeded by chart-level values kept OUTSIDE `authup.auth`
(`flameHub.authupAdminPassword` / `flameHub.authupClientSecret`, both `""` =
auto-generate), and hands it to the Authup subchart via:

```yaml
authup:
  auth:
    existingSecret: "flame-hub-auth"
  server:
    secretKeys:
      adminPasswordKey: "authup-admin-password"
      systemClientSecretKey: "authup-client-secret"
```

This chart's `secret.yaml` / `_secrets.tpl` / `auth.*` values are the same
pattern (this chart owns the shared Secret, the subchart only consumes it,
never the reverse - reconstructing Authup's own self-generated Secret name
would require duplicating Authup's own fullname and truncation rules), with
`authup/helm`'s own default key names (`admin-password`, `system-client-secret`)
instead of flame-hub's `authup-`-prefixed ones - see `architecture.md` rules
7-8. flame-hub's values.yaml carries a comment on this exact pattern
("existingSecret cannot be templated, unfortunately", about the OLDER
`charts/third-party` standalone chart) - this is precisely why every
name-ish value in `authup/helm` (the chart flame-hub depends on today) is
`tpl`-rendered, which is what removes the need for flame-hub's own
hardcoded-names workaround table. See `authup-helm.md` for the confirmed
Service-name and root-schema facts this depends on.

## Cross-chart global wiring (verified, `charts/flame-hub/values.yaml` around `global.flameHub`)

flame-hub keeps its Authup routing (public URL, ingress hostname, PostgreSQL
coordinates) under `global.flameHub.*`, read back inside the Authup
subchart's own context via `tpl` - precisely the mechanism this chart's
`global.dnpm.*` + `authup.server.publicUrl` / `authup.server.trustedOrigins`
/ `authup.server.ingress.hostname` (all single-quoted Go template strings,
evaluated in the SUBCHART's own context) reproduce. Confirms `architecture.md`
rule 9 is not a novel technique: it is the one already proven in production
by `flame-hub`, using the exact same `authup/helm` dependency this chart
also pins.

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
package instead of two). The root `.` package (`release-type: simple`,
version file `version.txt`) exists ONLY to produce a real GitHub release so
`releases_created` fires honestly - a lone `skip-github-release` chart
package never fires it, and after the first merged release PR every later
run then aborts PR creation ("there are untagged, merged release PRs
outstanding") while still exiting 0, silently stopping releases. See
`DESIGN.md` §4.1 and `.agents/conventions.md` for the full mechanism this
repo adopted from flame-hub's fix.

## `charts/third-party` - the predecessor standalone Authup chart (negative precedent)

Deploys Authup server-core only, hardcoded resource names, `authup/authup:latest`
+ `pullPolicy: Always`, a `start123` default secret, a busybox `nc` wait
initContainer, no escape hatches. This is the chart `authup/helm` itself was
written to replace (see `authup/helm`'s own
`.agents/references/privateaim-helm.md` for the detailed piece-by-piece
mapping). Not directly relevant to this chart's own work, since this repo
depends on the finished `authup/helm` rather than re-solving the same
problem, but worth knowing the lineage if a `dnpm-dip`-side Authup
regression ever needs historical context.

## Not yet cross-checked against this repo

`flame-node`'s worker/PVC pattern
(`charts/flame-hub/templates/server-core-worker/pvc.yaml`) was not compared
against this chart's own `backend/pvc.yaml` in detail - both solve "one
ReadWriteOnce PVC per stateful workload", but `flame-node`'s shape has not
been read closely against `backend/pvc.yaml`. Worth a look if a
portal/broker-proxy persistence need ever comes up (neither currently
persists anything).
