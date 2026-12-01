"""GitLab through `glab`: not built yet. The class exists so `for_url` can resolve a GitLab URL."""
from .base import GitHost, GitHostError


def _todo(*_a, **_k):
    raise GitHostError("gitlab: not built yet")


class GitLabHost(GitHost):
    name = "gitlab"
    pr_info = review_threads = comment = mark_ready = merge = pr_ref = parse_pr_url = search_prs = _todo
