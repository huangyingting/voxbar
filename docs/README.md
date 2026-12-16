# Documentation

| Document | For | What |
| --- | --- | --- |
| [PRODUCT_ARCHITECTURE_PLAN.md](PRODUCT_ARCHITECTURE_PLAN.md) | Everyone | What VoxBar does, how the app is layered, and the roadmap |
| [UI_DESIGN_SPEC.md](UI_DESIGN_SPEC.md) | App developers | Design tokens, components and messaging patterns (enforced by the design lint) |
| [design/adaptive-notes.md](design/adaptive-notes.md) | Product | The design behind adaptive notes, outputs and subjects |
| [SPEECH_PIPELINE.md](SPEECH_PIPELINE.md) | App developers | How a recording becomes a transcript: each step, its model and its thread |
| [PERFORMANCE.md](PERFORMANCE.md) | App developers | What a recording costs in CPU and battery, what saves it, and how to measure |
| [PERFORMANCE_LESSONS.md](PERFORMANCE_LESSONS.md) | App developers | What optimizing for battery and speed taught us: method, traps, a checklist |
| [SPEECH_LESSONS.md](SPEECH_LESSONS.md) | App developers | What evaluating and tuning speech taught us: models, real time, detection, noise, echo, speakers |
| [APP_DESIGN_LESSONS.md](APP_DESIGN_LESSONS.md) | App developers | What threads, state, settings and phones taught us about the app's design |
| [ENGINEERING_LESSONS.md](ENGINEERING_LESSONS.md) | Developers, maintainers | What native code, tests, CI and releases taught us, and why things are done as they are |
| [OPERATIONS.md](OPERATIONS.md) | Operators | Deploying VoxBar Cloud, alerts, playbooks, privacy obligations |
| [RELEASING.md](RELEASING.md) | Maintainers | Release channels, cutting a release, rollback, signing and stores |
| [legal/privacy.md](legal/privacy.md), [legal/terms.md](legal/terms.md) | Users | Privacy policy and terms of service (drafts; [中文](legal/privacy.zh-CN.md)) |

Elsewhere in the repository:

- [README.md](../README.md): the project in one page.
- [CONTRIBUTING.md](../CONTRIBUTING.md): setup, tests, lint, and what CI checks.
- [CHANGELOG.md](../CHANGELOG.md): what changed in each release.
- [SECURITY.md](../SECURITY.md): how to report a vulnerability.
- [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md): the licenses of bundled and downloaded components.
- [app/README.md](../app/README.md): the app's features, platforms, speech models and internals.
- [server/README.md](../server/README.md): the server's configuration, API, logs and metrics.
