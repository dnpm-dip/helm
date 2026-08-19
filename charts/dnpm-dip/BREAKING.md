# Breaking changes

This chart uses `0.major.minor` versioning while below 1.0.0: breaking
changes land on the middle digit (`fix!`/`feat!`, per
`.agents/conventions.md`). This file is the value-migration ledger for that
line. Add an entry here, in reverse-chronological order, the first time a
value moves, renames or changes meaning in a way an existing values file
would silently misconfigure.

## Format

Each entry is a `##` heading named after the chart version the change ships
in, followed by why the change happened and the exact value migration
required:

```markdown
## 0.2.0 (unreleased)

One sentence on why this broke (the upstream change, the bug it fixes, the
design correction).

- `old.values.path` -> `new.values.path`. What moves, unchanged or with a
  meaning change spelled out.
- Anything else a values file written against the previous minor needs to
  change: renamed rendered resources, renamed containers, a new required
  field, a changed default.
```

## The rule

A breaking value change is not done when the template change merges. It
needs both of these, together, in the same change, WHEN both are possible:

1. **An entry in this file** describing the migration, so an operator
   upgrading past that version knows what to edit in their own values file.
   Always required.
2. **A fail-loud tripwire in `templates/validations.yaml`** that names the
   old key and points at the new one, so a values file that still uses the
   old key gets a named `fail` at render time instead of a silently
   ignored, schema-swallowed value or a runtime misconfiguration.

**A tripwire is only possible when the old key still exists in
`values.yaml`** (a rename, a moved value, a changed default). Under this
chart's generated `values.schema.json` (strict, `additionalProperties:
false`, everywhere except the maps explicitly annotated open - see
`architecture.md`'s "Values conventions"), Helm validates a release's values
against the schema BEFORE any template renders. A key `values.yaml` still
declares reaches template evaluation even when a caller sets nothing under
it, so a tripwire reading that key can fire. A key `values.yaml` no longer
declares at all (a value REMOVED outright, not renamed) never reaches a
template: `helm` rejects it at the schema layer first, with its own generic
"Additional property `<key>` is not allowed", and a tripwire written for it
in `validations.yaml` would be unreachable dead code. In that case the
schema error IS the migration signal, and this file's entry documents the
removal and the replacement (if any) on its own, with no tripwire to write.
Verify which case applies empirically (`--set` the old key and read which
error comes back) rather than assuming.

## 0.2.0 (unreleased)

Authup is no longer optional. The portal's login flow and the backend's own
eager Authup bootstrap both require a running IdP, and this chart never
supported any deployment shape without one working end to end; the toggle
was dead weight, not a real choice. `Chart.yaml`'s `authup` dependency now
carries no `condition:`, matching `PrivateAIM/helm`'s `flame-hub` precedent.
This is a schema-layer break, not a `validations.yaml` tripwire: see "The
rule" above for why removed keys cannot get one.

- `externalAuthup.*` (`.url`, `.internalUrl`, `.clientId`, `.existingSecret`,
  `.existingSecretKey`) is removed with no replacement value. A values file
  that still sets any of these keys fails at `values.schema.json` validation
  ("Additional property `externalAuthup` is not allowed"), before any
  template renders. The backend's in-cluster Authup URL, its OAuth2 client
  id and its client-secret Secret are now always derived from the Authup
  subchart and this chart's own `auth.*` Secret; there is nothing left to
  point at an external instance.
- `authup.enabled` was never a real key (Authup's own root schema forbids
  it, and `values.yaml` never declared a default for it) and still is not.
  Setting it explicitly now fails Authup's own schema validation for the
  same reason as before, just with no `condition:` left in `Chart.yaml` to
  have consumed it first.
- If you were running with `authup.enabled=false` and `externalAuthup.url`
  pointed at an externally managed Authup instance: there is no supported
  migration inside this chart. Point that instance's own database at the
  Authup subchart's `externalDatabase` values (or its `existingSecret`) so
  the subchart manages the same data, or stay on a pre-`0.2.0` chart
  version.

The portal's public URL moves under `global:` in the same version, and it had
to: the Authup subchart's trusted origins are pre-wired in this chart's
`values.yaml` but rendered in the SUBCHART's own context, and Helm shares only
`global` values across that boundary. A portal URL kept under `portal:` could
therefore never reach `TRUSTED_ORIGINS`, so a split-hostname install (the
portal on its own FQDN) rendered Authup's trusted origins from
`global.dnpm.hostname` alone: the portal's origin was untrusted, the OAuth2
redirect rejected, every login dead. Silently, with no render error, and
unrepairable by hand, because Authup re-asserts the `admin-console` client's
redirect URI from its trusted origins on every boot.

- `portal.publicUrl` -> `global.dnpm.portalPublicUrl`. Same meaning (the
  browser-facing portal URL, `""` = derived from `global.dnpm.hostname`), new
  location. `portal.publicUrl` stays declared in `values.yaml` purely so the
  tripwire in `validations.yaml` can fire on it; leave it empty.
- New render failure, not a value change: `portal.ingress.hostname` naming a
  host that is not the host of the derived portal URL now fails. Setting only
  the Ingress hostname was the same dead login in a different spelling; point
  `global.dnpm.portalPublicUrl` at the URL that route serves.
- New render failure: `namespaceOverride` set without a matching
  `authup.namespaceOverride`. Authup reads its own key, so the previous
  behavior put this chart's objects in one namespace and the subchart's in
  another, leaving the shared auth Secret unreachable from Authup's pod and
  `AUTHUP_URL` pointing at a Service that is not there. Set both, or neither.
- Removed render failures, nothing to migrate: a release name longer than 45
  characters, a release name containing `authup`, `authup.nameOverride` and
  `authup.fullnameOverride` no longer fail the render. The Authup Service name
  is now derived from Authup's own naming rules rather than assumed, and its
  port follows `authup.server.service.ports.http` rather than a hardcoded
  3000.
