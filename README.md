# DNPM:DIP Helm Charts

Deploy [DNPM:DIP](https://github.com/dnpm-dip), a decentralized clinical
molecular tumor board data infrastructure, on Kubernetes.

[![lint-test](https://github.com/dnpm-dip/helm/actions/workflows/lint-test.yaml/badge.svg)](https://github.com/dnpm-dip/helm/actions/workflows/lint-test.yaml)
[![release](https://img.shields.io/github/v/release/dnpm-dip/helm?style=flat-square)](https://github.com/dnpm-dip/helm/releases)
[![license](https://img.shields.io/github/license/dnpm-dip/helm?style=flat-square)](./LICENSE)
[![Conventional Commits](https://img.shields.io/badge/Conventional%20Commits-1.0.0-%23FE5196?logo=conventionalcommits&logoColor=white)](https://conventionalcommits.org)

## Installation

Charts are published as OCI artifacts and as a classic Helm repository:

```bash
helm install my-node oci://ghcr.io/dnpm-dip/helm/dnpm-dip --version 0.1.0
# or
helm repo add dnpm-dip https://dnpm-dip.github.io/helm
helm install my-node dnpm-dip/dnpm-dip
```

## Charts

| Chart | Description |
|---|---|
| [dnpm-dip](./charts/dnpm-dip) | one DNPM:DIP node: API gateway, portal, and an optional Authup subchart |

See the [chart README](./charts/dnpm-dip/README.md) for every parameter and
the operational notes.

## Documentation

- [Chart parameters & operational notes](./charts/dnpm-dip/README.md)
- [Design record](./DESIGN.md): the architecture decisions behind this
  repository and the evidence they rest on

## Contributing

See [CONTRIBUTING.md](./CONTRIBUTING.md). Releases are automated with
release-please (Conventional Commits drive the chart version) and published
via [hevi](https://github.com/tada5hi/hevi) to `https://dnpm-dip.github.io/helm`
and to GHCR (OCI).

## License

[MIT](./LICENSE)
