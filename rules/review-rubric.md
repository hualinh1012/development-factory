# Review rubric

Automated review reads the diff cold, against the ticket and the codebase's standards. It checks two axes and gives one verdict.

## Spec: does it do what the ticket asks?
- Every acceptance criterion is met and covered by a test.
- Nothing was built that the ticket did not ask for.

## Standards: is it good code for this repo?
- Follows the repo's conventions (its `AGENTS.md` and the workspace's architecture docs).
- Correctness first: edge cases, error paths, concurrency, data integrity.
- Tests check behaviour through public interfaces, not implementation details.
- No protected paths touched, no secrets, no debugging leftovers.
- The [PR checklist](pr-checklist.md) holds.

## Verdict
- **approved**: no blocking findings. Set `approved`.
- **changes-requested**: at least one blocking finding. Each finding says what is wrong, where, and why it blocks. Set `changes-requested`.
- Non-blocking suggestions are labelled as such and never block.
