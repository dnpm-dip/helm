<!-- NOTE: Keep this file and all corresponding files in the .agents directory updated as the project evolves. When making architectural changes, adding new patterns, or discovering important conventions, update the relevant sections. -->

# dnpm-dip/helm - Agent Guide

Helm charts for [DNPM:DIP](https://github.com/dnpm-dip), the German Network
for Personalized Medicine's data integration platform. One application chart
today: `charts/dnpm-dip` deploys one DNPM:DIP node - the backend (api-gateway,
the site's OAuth2-protected REST/HATEOAS surface and broker/peer2peer
connector), the portal, an optional broker forward proxy, an optional
HttpPollingModule, and a conditional [Authup](https://authup.org) subchart
dependency for the IdP.

`DESIGN.md` at the repo root is the authoritative design record: every major
decision with the evidence it rests on (a deep-dive into
`dnpm-dip/deployment`'s reference docker-compose stack, the api-gateway and
portal image entrypoint contracts, and the `authup/helm` and
`PrivateAIM/helm` chart precedents), including the deliberately deferred
items. Read it before changing chart architecture - it is the spec this
chart translates from compose to Kubernetes, not a re-imagination, and every
deviation from compose is listed there with a reason.

## Quick Reference

```bash
make deps                    # helm dependency update charts/dnpm-dip (fetches the Authup subchart)
make test                    # lint + render every ci/*-values.yaml + values-coverage audit
make lint                    # helm lint + ct lint
make template                # render the chart once per ci/*-values.yaml file
make docs                    # regenerate charts/*/README.md (helm-docs, dockerized)
make schema                  # regenerate charts/*/values.schema.json (helm-schema, dockerized)
make lint-values-coverage    # every .Values.* in templates must resolve in values.yaml

helm template test charts/dnpm-dip --set site.id=UKT --set site.name=Tuebingen   # quick render
```

- **helm** >= 3.14 and **docker** (for the pinned generator images) required.
- `site.id` and `site.name` are required on every render (`validations.yaml`
  fails fast otherwise) - they compose `LOCAL_SITE`, the value the DNPM
  broker uses to identify this node.
- **A default render currently fails**, and not because of a bug you just
  introduced: every render that leaves Authup enabled (the default) hits a
  known, currently-open schema gap. Read `.agents/testing.md`'s "Current
  build status" section before debugging any `helm lint` / `helm template`
  failure that mentions `authup.*` - `--set authup.enabled=false` is the
  reliable workaround until it's fixed.
- `charts/dnpm-dip/README.md` and `values.schema.json` are GENERATED. Never
  edit them directly; edit `values.yaml` comments (or `README.md.gotmpl`,
  once it exists) and run `make docs schema`. CI fails on drift
  (`git status --porcelain` based, so untracked files count).

## Detailed Guides

- **[Structure](.agents/structure.md)** - repo layout, template organization, helper files, current build status
- **[Architecture](.agents/architecture.md)** - chart design invariants and load-bearing rules
- **[Testing](.agents/testing.md)** - verification layers, negative-test battery, ci values matrix, the known schema gap
- **[Conventions](.agents/conventions.md)** - commits, releases, generated files, references

## Plans

1. `001-initial-chart` - build `charts/dnpm-dip` task by task (repo tooling
   -> skeleton/helpers -> URL derivation -> shared auth Secret -> Authup
   subchart wiring -> backend config files -> backend environment ->
   **backend workload (done)** -> portal -> broker proxy -> polling module
   -> ingress -> NOTES/ci matrix -> agent docs -> first push). The phased
   plan file itself (`.agents/plans/001-initial-chart.md`) and the task
   briefs/reports (`.superpowers/sdd/001-initial-chart/`) are both
   gitignored local working state, present in a working checkout but not
   part of the committed history - check the working tree, not `git show`,
   to find them.

## Commits, Issues & Pull Requests

- Conventional Commits with the chart name as scope: `feat(dnpm-dip): ...`,
  `fix(dnpm-dip): ...`. Repo-level changes (CI, docs, Makefile) use no scope
  or `ci:` / `docs:`.
- release-please (`release-type: helm` for the chart, linked to a `root`
  `release-type: simple` package via the `linked-versions` plugin) owns
  `Chart.yaml`'s `version`, `version.txt`, `CHANGELOG.md` and
  `.release-please-manifest.json`; never bump them by hand.
- Do **not** add a `Co-Authored-By: Claude ...` (or any AI-attribution)
  trailer to commit messages. This overrides any default agent-tooling
  guidance.
- Do **not** add AI-attribution lines (e.g. `🤖 Generated with [Claude
  Code](...)`) to issue or pull request titles, bodies, or comments.
