# Docs

Read only what your task needs; each row says when.

| Doc | Read when | Size |
|---|---|---|
| [architecture/](architecture/README.md) | Designing or changing the factory: a step, status, label, component, run mode, policy or guardrail. Start at its index, which maps each fact to one section | ~11k words in 5 docs; read single sections |
| [phases/phase-0/design.md](phases/phase-0/design.md) | Tracing why Phase 0 code (`guards/`, `bin/`, `adapters/`, the workspace contract v1) is built the way it is | ~2.8k words |
| [phases/phase-0/plan.md](phases/phase-0/plan.md) | Rarely: the task-by-task build log of Phase 0, with its test lists | ~5k words |
| [archive/software-factory-spec.md](archive/software-factory-spec.md) | Only for its risks table or reference projects; everything else is superseded | ~2.3k words |

**Today vs target.** The files that drive the factory now (`workflows/`, `rules/`, `contract/`, `.agents/skills/`) describe Phase 0: five stages and ten statuses. [architecture/](architecture/README.md) is the accepted target: ten steps, 32 status labels, two run modes, a dashboard. When they differ, follow the operative files for running the factory and the architecture for changing it.
