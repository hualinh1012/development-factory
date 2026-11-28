# Triage labels

Which label in our tracker means each factory status. The factory reads this table (left column: factory status, right column: our label). Status labels are exclusive; only the factory's step worker sets them.

| Factory status | Label in our tracker |
|---|---|
| `intake` | `intake` |
| `triage` | `needs-triage` |
| `triaging` | `triaging` |
| `needs-info` | `needs-info` |
| `ready-for-agent` | `ready-for-agent` |
| `ready-for-human` | `ready-for-human` |
| `designing` | `designing` |
| `blocked` | `blocked` |
| `planned` | `planned` |
| `implementing` | `implementing` |
| `in-review` | `in-review` |
| `reviewing` | `reviewing` |
| `changes-requested` | `changes-requested` |
| `fixing` | `fixing` |
| `approved` | `approved` |
| `merging` | `merging` |
| `awaiting-merge` | `awaiting-merge` |
| `merged` | `merged` |
| `harvesting` | `harvesting` |
| `ready-to-test` | `ready-to-test` |
| `testing` | `testing` |
| `test-failed` | `test-failed` |
| `ready-to-deploy` | `ready-to-deploy` |
| `deploying` | `deploying` |
| `awaiting-deploy` | `awaiting-deploy` |
| `deployed` | `deployed` |
| `verifying` | `verifying` |
| `deploy-failed` | `deploy-failed` |
| `needs-human` | `needs-human` |
| `wontfix` | `wontfix` |
| `done` | `done` |
| `XS` | `size:XS` |
| `S` | `size:S` |
| `M` | `size:M` |
| `L` | `size:L` |

Create the labels once with `trackers/<type>/adapter --workspace <this workspace> ensure-labels` from the factory.
