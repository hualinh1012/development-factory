# Docs

Read only what your task needs; each row says when.

| Doc | Read when | Size |
|---|---|---|
| [architecture/](architecture/README.md) | Designing or changing the factory: a step, status, label, component, run mode, policy or guardrail. Start at its index, which maps each fact to one section | ~11k words in 5 docs; read single sections |
| [phases/phase-1/conformance-review-before-build.md](phases/phase-1/conformance-review-before-build.md) | Checking what Phase 0 lacked against architecture 1.0, and the decisions that resolved gaps in the architecture itself | ~1k words |
| [phases/phase-1/conformance-review-after-build.md](phases/phase-1/conformance-review-after-build.md) | Checking how the 1.0 build conforms, and which divergences remain | ~0.8k words |
| [phases/phase-1/build.md](phases/phase-1/build.md) | Finding where each 1.0 component lives, what is verified, and what is still open | ~1k words |
| [phases/gitlab-jira/design.md](phases/gitlab-jira/design.md) | Tracing why the Jira tracker, the GitLab host, the product workflow settings (intake, status mirror, close, `pr.ready`) and the host-neutral step skills are built the way they are | ~3k words |
| [phases/gitlab-jira/plan.md](phases/gitlab-jira/plan.md) | Rarely: the task-by-task build log of the GitLab and Jira work | ~3.5k words |
| [phases/phase-1-optimize/retro-first-rounds.md](phases/phase-1-optimize/retro-first-rounds.md) | Learning what the first live rounds showed | ~0.4k words |
| [phases/phase-1-optimize/log.md](phases/phase-1-optimize/log.md) | Finding what the optimize stage changed, how it was verified, and what is open | ~0.4k words |
| [phases/phase-0/design.md](phases/phase-0/design.md) | Tracing why Phase 0 code (`guards/`, `bin/`, `adapters/`, the workspace contract v1) is built the way it is | ~2.8k words |
| [phases/phase-0/plan.md](phases/phase-0/plan.md) | Rarely: the task-by-task build log of Phase 0, with its test lists | ~5k words |
| [archive/software-factory-spec.md](archive/software-factory-spec.md) | Only for its risks table or reference projects; everything else is superseded | ~2.3k words |

**Today vs target.** The files that drive the factory (`workflows/`, `rules/`, `contract/`, `skills/`) implement [architecture 1.0](architecture/README.md): ten steps, 32 statuses, two run modes, a dashboard. When they differ, the operative files say how the factory runs today, and the [build log](phases/phase-1/build.md) lists what is still open.
