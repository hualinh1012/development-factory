"""The git host interface: what the worker and supervisor need from a host, whatever it is. Agents never
call this; it runs in the worker only."""


class GitHostError(Exception):
    pass


class GitHost:
    name = ""
    GOOD = set()     # check states that count as passing
    BAD = set()      # check states that count as failing

    def pr_info(self, url):
        """The PR as {number, url, state, draft, head, base, branch, mergeable, merge_commit, files, checks,
        reviews, comments}; checks are [{name, state}] with states from GOOD, BAD or PENDING."""
        raise NotImplementedError

    def review_threads(self, url):
        raise NotImplementedError

    def comment(self, url, body):
        raise NotImplementedError

    def mark_ready(self, url):
        raise NotImplementedError

    def merge(self, url, head):
        raise NotImplementedError

    def pr_ref(self, number):
        """The ref a fetch from origin uses to get the PR's head commit."""
        raise NotImplementedError

    def parse_pr_url(self, url):
        """(repo path, number) of a PR URL of this host, else None."""
        raise NotImplementedError

    def canonical_url(self, url):
        """The PR URL cut at its number (no /files, #fragment, ...), or None when it is not one of this host's."""
        raise NotImplementedError

    def search_prs(self, repo_path, ref):
        """URLs of the repo's PRs whose title or head branch names `ref`."""
        raise NotImplementedError

    def unresolved_threads(self, url):
        """Review threads still open on the PR: [{"author", "body"}] of each thread's first comment."""
        firsts = [(t["comments"] or [{"author": "", "body": ""}])[0] for t in self.review_threads(url) if not t["resolved"]]
        return [{"author": c["author"], "body": c["body"]} for c in firsts]

    def checks_red(self, info):
        return [c["name"] or "?" for c in info["checks"] if c["state"] in self.BAD]

    def checks_green(self, info):
        return bool(info["checks"]) and all(c["state"] in self.GOOD for c in info["checks"])
