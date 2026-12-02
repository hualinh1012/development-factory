"""Tracker adapters (C-app §8). Each backend implements a handful of primitives on labels, comments
and open/closed; the claim protocol and status handling live once, in `base.Tracker`."""
from ..config import ConfigError


def load(ws):
    t = ws.tracker_cfg.get("type")
    if t == "github":
        from .github import GitHubTracker
        return GitHubTracker(ws)
    if t == "local":
        from .local import LocalTracker
        return LocalTracker(ws)
    if t == "jira":
        from .jira import JiraTracker
        return JiraTracker(ws)
    if not t:
        raise ConfigError(f"{ws.path}/repos.yaml has no tracker.type (workspace contract v2)")
    raise ConfigError(f"unsupported tracker type '{t}' (supported: github, local, jira)")
