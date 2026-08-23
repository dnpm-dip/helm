# Changelog

## [0.2.0](https://github.com/dnpm-dip/helm/compare/dnpm-dip-0.1.0...dnpm-dip-0.2.0) (2026-08-23)


### ⚠ BREAKING CHANGES

* **dnpm-dip:** portal.publicUrl moves to global.dnpm.portalPublicUrl. The old key stays declared so validations.yaml can fail on it by name, and portal.ingress.hostname naming a host the derived portal URL does not name now fails too: it was the same dead login in a different spelling.
* **dnpm-dip:** always deploy authup as a required subchart

### Features

* **dnpm-dip:** add install notes and the ci scenario matrix ([ccf471e](https://github.com/dnpm-dip/helm/commit/ccf471e32ed131d303a5485893e72971d1c3e3b7))
* **dnpm-dip:** add the backend workload ([edf3539](https://github.com/dnpm-dip/helm/commit/edf3539415e2776c44b25ffcfdcf98447937d96b))
* **dnpm-dip:** add the broker forward proxy ([d921439](https://github.com/dnpm-dip/helm/commit/d921439e17f4901d49f5d976e56bab25765e387f))
* **dnpm-dip:** add the chart skeleton with shared helpers ([f17869e](https://github.com/dnpm-dip/helm/commit/f17869e2f2645bbaf50d73036bb72888c9c853d2))
* **dnpm-dip:** add the chart-owned shared auth secret ([ae15008](https://github.com/dnpm-dip/helm/commit/ae15008a61aea0c24bc3a98d9f6602f911f396f4))
* **dnpm-dip:** add the polling module and its proxy intake ([2a13c78](https://github.com/dnpm-dip/helm/commit/2a13c78442486bf3744ea2a8a849e6d4504475d0))
* **dnpm-dip:** add the portal workload ([7329841](https://github.com/dnpm-dip/helm/commit/732984105069665389c131e7fc48b5d25fb12204))
* **dnpm-dip:** always deploy authup as a required subchart ([150e8d2](https://github.com/dnpm-dip/helm/commit/150e8d28efda4d15ecf8c6ebccb14c4253147114))
* **dnpm-dip:** compose the backend environment ([1003c1c](https://github.com/dnpm-dip/helm/commit/1003c1c41372714f668ec007f2f417c118703665))
* **dnpm-dip:** derive public URLs from one hostname and guard the site identity ([0b0634c](https://github.com/dnpm-dip/helm/commit/0b0634ca5282e70f622da208688f2a3aeb36575d))
* **dnpm-dip:** derive the authup wiring from the shared hostname ([7bacad0](https://github.com/dnpm-dip/helm/commit/7bacad09a28a63990a0eab506d65036bd65c5c61))
* **dnpm-dip:** render the backend configuration files ([4ebfec3](https://github.com/dnpm-dip/helm/commit/4ebfec372d458749ab8b6891285e6f75676ed42a))
* **dnpm-dip:** route the node through ingress and httproute ([7ba99ea](https://github.com/dnpm-dip/helm/commit/7ba99ead87f7c95fe55b941404daab226c1d0dfc))
* **dnpm-dip:** wire authup as a conditional subchart ([0260d1d](https://github.com/dnpm-dip/helm/commit/0260d1d3323b71af5db58bae535a4d31e8f4bbec))


### Bug Fixes

* **dnpm-dip:** bound wait-for-authup on elapsed time, not a success-consuming counter ([f32619f](https://github.com/dnpm-dip/helm/commit/f32619fe5b2a1a25495977a662715d05a38af2bd))
* **dnpm-dip:** derive the Authup Service name and port instead of refusing them ([e156786](https://github.com/dnpm-dip/helm/commit/e1567866aa7e885914f78ee3f67188eb434af111))
* **dnpm-dip:** escape values interpolated into the generated config.xml ([8b31e0c](https://github.com/dnpm-dip/helm/commit/8b31e0c06b98c1837c802c5379f3eb84b4cf0ab1))
* **dnpm-dip:** fail when backend.config collides with a derived env var ([3d858e1](https://github.com/dnpm-dip/helm/commit/3d858e1f7d078b3812643aad50bac95010cbae9b))
* **dnpm-dip:** fail when namespaceOverride and authup.namespaceOverride disagree ([71a147c](https://github.com/dnpm-dip/helm/commit/71a147cebb61103cadf3a6d739ec36d3ae06bfe9))
* **dnpm-dip:** give the broker proxy the capabilities nginx needs to start ([3068c2a](https://github.com/dnpm-dip/helm/commit/3068c2a313ce08d4cffb3477b45f126af3008c1f))
* **dnpm-dip:** guard Gateway API route hostnames against the public URL host ([d9f8862](https://github.com/dnpm-dip/helm/commit/d9f8862c5da045a02cb2d05c8dcb84c607a43f5e))
* **dnpm-dip:** keep the authup subchart values open in the generated schema ([b61b0bb](https://github.com/dnpm-dip/helm/commit/b61b0bb26a9db2d174c11e5e41ef98c558aad128))
* **dnpm-dip:** make broker proxy certificate material optional ([9acabf0](https://github.com/dnpm-dip/helm/commit/9acabf0d69c186e457dd91ef3d5069dc33e29fcd))
* **dnpm-dip:** make the ci scenarios independent of external network reachability ([913f2f0](https://github.com/dnpm-dip/helm/commit/913f2f06a06c5ef4bd5dbd56e8f5c23b6d5513fa))
* **dnpm-dip:** make the readme example render and drop the redundant eager url-scheme guard ([97dc06b](https://github.com/dnpm-dip/helm/commit/97dc06b16b5f5669eef2b57eaf9b9a70dc04a33a))
* **dnpm-dip:** make the workloads start and the /api route reach the backend ([b1f4137](https://github.com/dnpm-dip/helm/commit/b1f4137b5e142dc1c4994b593cc41c4ec2b5aa6d))
* **dnpm-dip:** move the portal's public URL under global so Authup trusts its origin ([d2d0f0d](https://github.com/dnpm-dip/helm/commit/d2d0f0da2a5ddd3a4f0231559d2609dfc7bb4098))
* **dnpm-dip:** raise memory requests to measured steady-state usage ([77a5d74](https://github.com/dnpm-dip/helm/commit/77a5d74126dab117070e70af2b48118cefbfce29))
* **dnpm-dip:** read the backend service port instead of hardcoding it ([743e440](https://github.com/dnpm-dip/helm/commit/743e440f0647253f49586d15b0172d3242316188))
* **dnpm-dip:** render the chart version once so release PRs do not drift ([64f50a0](https://github.com/dnpm-dip/helm/commit/64f50a0a7f8b8b9c6a14724327d33daaa362dabc))
* **dnpm-dip:** resolve the broker proxy's queue upstream dynamically ([753ea27](https://github.com/dnpm-dip/helm/commit/753ea2735edbadc6a82602a345c28e06fc4466cf))
* **dnpm-dip:** size the jvm heap from the container limit ([587f262](https://github.com/dnpm-dip/helm/commit/587f262487bc482f9497ecd3995de3fce1b2efdf))
* **dnpm-dip:** wait for an Authup that can serve, not one that answers / ([5cd0cf5](https://github.com/dnpm-dip/helm/commit/5cd0cf55289c4c20d3fbdfdd127ede392a25d11b))
* **dnpm-dip:** wait for authup before starting the backend ([143a38b](https://github.com/dnpm-dip/helm/commit/143a38b18e9caea3a8cf6e27d9ebf68e58fe894c))
