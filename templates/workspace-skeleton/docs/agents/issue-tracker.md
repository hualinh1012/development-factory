# Issue tracker

How agents read and comment on tickets for this product, with the exact commands. For GitHub Issues:

- Read: `gh issue view <n> --json number,title,body,labels,comments`
- List: `gh issue list --label <label> --json number,title,labels`
- Comment: `gh issue comment <n> --body-file <file>`

Agents never add or remove status labels, close tickets or create tickets themselves: they end a run with `result.json`, and the factory's step worker does that through the tracker adapter.
