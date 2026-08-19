# Breaking changes

This chart uses `0.major.minor` versioning while below 1.0.0: breaking
changes land on the middle digit (`fix!`/`feat!`, per
`.agents/conventions.md`). This file is the value-migration ledger for that
line: nothing has shipped past the initial `0.1.0` yet, so there are no
entries below. Add one here, in reverse-chronological order, the first time
a value moves, renames or changes meaning in a way an existing values file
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
needs both of these, together, in the same change:

1. **An entry in this file** describing the migration, so an operator
   upgrading past that version knows what to edit in their own values file.
2. **A fail-loud tripwire in `templates/validations.yaml`** that names the
   old key and points at the new one, so a values file that still uses the
   old key gets a named `fail` at render time instead of a silently
   ignored, schema-swallowed value or a runtime misconfiguration.
