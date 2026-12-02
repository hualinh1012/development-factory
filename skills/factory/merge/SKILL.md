---
name: merge
description: "Factory step L8 Merge: the rules the merge script applies, for people and the local conductor checking why a PR was or wasn't merged."
disable-model-invocation: true
---

# Merge

Step **L8 Merge** ([steps](../../../workflows/steps.md)) is a script in the step worker (`bin/factory-step L8 <product>`), not an agent. No agent merges: the guards refuse a PR merge (`glab mr merge`, and on GitHub `gh pr merge`) in every agent run.

Under the product's merge policy:
- **`human`** (the default): the worker claims the ticket and hands it to a person as `awaiting-merge`. When a person merges the PR, the supervisor sets `merged`.
- **`factory`**: the worker merges only when every condition of [BR-8](../../../docs/architecture/B-business-architecture.md#5-business-rules) holds, checked on the PR itself:
  1. the latest **signed** factory verdict on the PR approves its current head commit,
  2. that verdict says the change is a two-way door,
  3. every check on the PR is green, and there is at least one,
  4. the ticket's size is eligible (`XS`/`S` or the policy's narrower list),
  5. no changed file matches a protected glob (the workspace's, the repo's, or the factory's CI defaults),
  6. nobody requested changes after the verdict,
  7. the factory holds its signing key.
  Any failure → `awaiting-merge`, with the failed conditions in the report.

To see why a ticket went to `awaiting-merge`, read its latest L8 report comment.
