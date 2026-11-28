# PR checklist

Every agent PR satisfies all of these when it is opened. Agent PRs are never drafts: the worker marks a draft ready when L4 ends.

- [ ] Linked to its ticket; the PR body follows [templates/pr.md](../templates/pr.md)
- [ ] One ticket, one repo, one focused change
- [ ] Tests added or updated for every behaviour change, and the repo's test command passes
- [ ] No edits to protected paths; no secrets; no unrelated formatting churn
- [ ] Repo-local docs updated if commands or setup changed
- [ ] The merge risk is stated: one-way or two-way door, and the blast radius
- [ ] Base is the repo's `branch` from `repos.yaml`; the head is a feature branch, never `branch`, `release_branch` or the default branch; nothing force-pushed
