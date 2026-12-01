"""Git host operations the worker and supervisor need: read a PR, post the factory verdict, mark ready and
merge. One `GitHost` backend per host; `for_url` and `for_repo` pick it. The module-level names below are the
GitHub backend's, kept for callers that predate the interface. Agents never call this; it runs in the worker only."""
import re

from .base import GitHost, GitHostError
from .github import GitHubHost
from .gitlab import GitLabHost


def _backend(host):
    if host not in ("github", "gitlab"):
        raise GitHostError(f"unknown git host: {host}")
    return GitHubHost() if host == "github" else GitLabHost()


def for_url(url):
    """The backend for a PR URL, by its host: gitlab.com is GitLab; any other https host is GitHub, since
    `gh` serves GitHub Enterprise and every host it is configured for. A string that is no URL raises."""
    m = re.match(r"^https?://(?:[^@/]+@)?([^/:]+)", url or "", re.I)
    if not m:
        raise GitHostError(f"no git host for URL: {url}")
    return GitLabHost() if m.group(1).lower() == "gitlab.com" else GitHubHost()


def for_repo(repo_cfg):
    """The backend for a repos.yaml entry (its `host:` or the host inferred from its URL)."""
    from .. import config
    return _backend(config.host_of_repo(repo_cfg))


_github = GitHubHost()
GOOD, BAD = _github.GOOD, _github.BAD
pr_info, review_threads, unresolved_threads = _github.pr_info, _github.review_threads, _github.unresolved_threads
checks_red, checks_green = _github.checks_red, _github.checks_green
comment, mark_ready, merge, linked_prs = _github.comment, _github.mark_ready, _github.merge, _github.linked_prs
