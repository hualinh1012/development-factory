# Issue tracker

How step runs read tickets for this product, with the exact commands. For GitHub Issues:

- Read: `gh issue view <n> --json number,title,body,labels,comments`
- List: `gh issue list --label <label> --json number,title,labels`

Step runs never comment on tickets, add or remove labels, close tickets or create them: they end a run with `result.json`, and the factory's step worker does that through the tracker adapter.
