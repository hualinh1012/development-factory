# Eligibility for agent implementation

A ready ticket goes to `ready-for-agent` only if **all** of these hold. Otherwise it goes to `ready-for-human`.

- It passes the [Definition of Ready](definition-of-ready.md).
- Size is `XS` or `S`.
- It touches exactly one repo (triage splits multi-repo tickets first).
- It does not touch any path matched by a `protected` glob in the workspace `repos.yaml`.
- The workspace has not marked the area as human-only in its `AGENTS.md`.

`ready-for-agent` **is** the eligibility flag; there is no separate label for it. Widening these rules (bigger sizes, more repos) happens only through a factory change backed by metrics.
