"""Factory and workspace configuration: steps.yaml, repos.yaml, the labels map, the product policy."""
import json
import os
import re
import subprocess
import sys

FACTORY = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
TIERS = ["small", "medium", "large"]
# Paths every product protects by default (BR-7): CI configuration.
DEFAULT_PROTECTED = [".github/workflows/**", ".github/actions/**", ".gitlab-ci.yml", ".gitlab-ci/**",
                     ".circleci/**", ".buildkite/**", "Jenkinsfile", "azure-pipelines.yml", ".drone.yml",
                     "bitbucket-pipelines.yml"]


class ConfigError(Exception):
    pass


def _guards():
    """guards/lib/common.py: the one implementation of globs and of where workspace files live."""
    lib = os.path.join(FACTORY, "guards", "lib")
    if lib not in sys.path:
        sys.path.insert(0, lib)
    import common
    return common


def glob_match(relpath, globs):
    return _guards().glob_match(relpath, globs)


def factory_file(ws, name):
    return _guards().factory_file(ws, name)


def find_workspace(start):
    return _guards().find_workspace(os.path.realpath(start))


def onboarded(ws):
    return os.path.isfile(factory_file(ws, "repos.yaml"))


def product_names():
    """The products the factory works on here: folders under products/ that have .factory/repos.yaml
    and are enabled in products/catalog.yaml."""
    from . import catalog
    d = products_dir()
    if not os.path.isdir(d):
        return []
    on = {n for n, e in catalog.load().items() if e["enabled"]}
    return sorted(n for n in os.listdir(d) if n in on and onboarded(os.path.join(d, n)))


def load_yaml(path):
    if not os.path.isfile(path):
        raise ConfigError(f"missing file: {path}")
    r = subprocess.run(["yq", "-o=json", ".", path], capture_output=True, text=True)
    if r.returncode != 0:
        raise ConfigError(f"{path} does not parse: {r.stderr.strip()}")
    return json.loads(r.stdout or "null") or {}


_STEPS = None


def steps_config():
    global _STEPS
    if _STEPS is None:
        _STEPS = load_yaml(os.path.join(FACTORY, "workflows", "steps.yaml"))
    return _STEPS


def step_def(step):
    s = steps_config()["steps"].get(step)
    if not s:
        raise ConfigError(f"unknown step '{step}'; steps: {' '.join(steps_config()['order'])}")
    return dict(s, id=step)


def all_statuses():
    return list(steps_config()["statuses"].keys())


def working_statuses():
    """{working status: (step, input status)}"""
    out = {}
    for sid, s in steps_config()["steps"].items():
        for inp, wk in zip(s["input"], s["working"]):
            out[wk] = (sid, inp)
    return out


def products_dir():
    return os.environ.get("FACTORY_PRODUCTS_DIR") or os.path.join(FACTORY, "products")


# ---------------------------------------------------------------- labels doc

DEFAULT_LABELS = {"triage": "needs-triage"}
_ROW = re.compile(r"^\|\s*`([^`]+)`\s*\|\s*`([^`]+)`\s*\|(?:\s*([^|]*?)\s*\|)?")


def parse_labels_doc(text):
    """Map factory status → label string from the workspace labels doc's table rows
    (`| \\`status\\` | \\`label\\` |`). Unmapped statuses use the factory default.
    An optional third column names the tracker's own status the worker mirrors a factory status to;
    only non-empty cells are returned, as {factory status: tracker status}."""
    found = {}
    tracker_status = {}
    mirror = False  # the nearest table header above has a "Tracker status" third column
    for line in text.splitlines():
        line = line.strip()
        m = _ROW.match(line)
        if not m:
            if line.startswith("|") and not re.fullmatch(r"[|\s:-]+", line):  # a header, not the |---| rule
                cells = [c.strip(" `	").lower() for c in line.strip("|").split("|")]
                mirror = len(cells) >= 3 and cells[2] == "tracker status"
            continue
        if m:
            found[m.group(1).strip()] = m.group(2).strip()
            if mirror and m.group(3):
                tracker_status[m.group(1).strip()] = m.group(3)
    labels = {}
    for st in all_statuses():
        if st == "none":
            continue
        labels[st] = found.get(st, DEFAULT_LABELS.get(st, st))
    for size in steps_config()["sizes"]:
        labels["size:" + size] = found.get(size, "size:" + size)
    return labels, found, tracker_status


# ---------------------------------------------------------------- workspace

class Workspace:
    def __init__(self, path):
        self.path = os.path.realpath(path)
        self.repos_yaml = load_yaml(factory_file(self.path, "repos.yaml"))
        self.name = os.path.basename(self.path)
        self.product = self.repos_yaml.get("product") or self.name
        agents = self.repos_yaml.get("agents") or {}
        self.labels_doc = self._doc(agents.get("labels"), "labels.md")
        self.tracker_doc = self._doc(agents.get("issue_tracker"), "issue-tracker.md")
        text = open(self.labels_doc).read() if os.path.isfile(self.labels_doc) else ""
        self.labels, self.mapped, self.tracker_status = parse_labels_doc(text)
        self.status_of_label = {v: k for k, v in self.labels.items() if not k.startswith("size:")}
        self.size_of_label = {v: k[5:] for k, v in self.labels.items() if k.startswith("size:")}
        pol_path = factory_file(self.path, "factory-policy.yaml")
        self.policy_raw = load_yaml(pol_path) if os.path.isfile(pol_path) else {}
        self.policy = Policy(self.policy_raw)

    def _doc(self, override, default):
        """A doc's path: `agents.*` in repos.yaml, relative to the workspace root, else in .factory/."""
        return os.path.join(self.path, override) if override else factory_file(self.path, default)

    @classmethod
    def for_product(cls, product, allow_disabled=False):
        p = os.path.join(products_dir(), product)
        if not os.path.isdir(p):
            raise ConfigError(f"no workspace at {p} (run bin/bootstrap.sh first)")
        if not onboarded(p):
            raise ConfigError(f"product '{product}' is not onboarded: {p} has no .factory/ (use the product-onboard skill)")
        if not allow_disabled:
            from . import catalog
            why = catalog.disabled_reason(product)
            if why:
                raise ConfigError(why)
        return cls(p)

    @property
    def tracker_cfg(self):
        return self.repos_yaml.get("tracker") or {}

    @property
    def workflow(self):
        """Per-product workflow settings from `tracker:`. None = unset = the factory's default behaviour;
        `close: {}` means a person closes tickets."""
        t = self.tracker_cfg
        return {"intake": t.get("intake"), "close": t.get("close"), "board": t.get("board")}

    def repo_pr_ready(self, name):
        """Who un-drafts a repo's factory PRs: "factory" (default) or "person"."""
        r = self.repo(name) or {}
        return (r.get("pr") or {}).get("ready") or "factory"

    @property
    def deploy_cfg(self):
        return self.repos_yaml.get("deploy") or {}

    def repo(self, name):
        for r in self.repos_yaml.get("repos") or []:
            if r.get("name") == name:
                return r
        return None

    @property
    def single_repo(self):
        """The repo that is the workspace itself (`path: .`), or None."""
        for r in self.repos_yaml.get("repos") or []:
            if r.get("path") == ".":
                return r
        return None

    def repo_dir(self, name):
        r = self.repo(name)
        if r and r.get("path") == ".":
            return self.path
        return os.path.join(self.path, "repos", name)

    def protected_globs(self, repo_name=None):
        globs = list(DEFAULT_PROTECTED) + _as_list(self.repos_yaml.get("protected"))
        r = self.repo(repo_name) if repo_name else None
        if r:
            globs += _as_list(r.get("protected"))
        return globs


_HOSTS = {"github.com": "github", "gitlab.com": "gitlab"}


def host_of_repo(repo_cfg):
    """The git host of a repos.yaml entry: `host:` if set, else inferred from the URL's domain."""
    if repo_cfg.get("host"):
        return repo_cfg["host"]
    url = repo_cfg.get("url") or ""
    m = re.match(r"^(?:[a-z+]+://)?(?:[^@/]+@)?([^/:]+)", url)
    domain = m.group(1).lower() if m else ""
    if domain in _HOSTS:
        return _HOSTS[domain]
    raise ConfigError(f"repo {repo_cfg.get('name')}: set host: (github | gitlab) for {domain}")


def _as_list(v):
    if v is None:
        return []
    return [v] if isinstance(v, str) else list(v)


# ---------------------------------------------------------------- policy

class Policy:
    """factory-policy.yaml merged over the factory defaults. A product may only tighten limits
    and narrow eligible sizes (BR-13); looser values are ignored and listed in `warnings`."""

    def __init__(self, raw):
        self.raw = raw or {}
        self.warnings = []
        cfg = steps_config()
        self.limits = dict(cfg["limits"])
        for k, v in (self.raw.get("limits") or {}).items():
            if k not in self.limits:
                self.warnings.append(f"unknown limit '{k}' ignored")
            elif not isinstance(v, int) or v > self.limits[k]:
                self.warnings.append(f"limit {k}={v} is looser than the factory's {self.limits[k]}; ignored")
            else:
                self.limits[k] = v
        sizes = self.raw.get("eligible_sizes")
        self.eligible_sizes = ["XS", "S"]
        if sizes is not None:
            bad = [s for s in sizes if s not in ("XS", "S")]
            if bad:
                self.warnings.append(f"eligible sizes {bad} are looser than XS/S; ignored")
            self.eligible_sizes = [s for s in sizes if s in ("XS", "S")]

    def mode(self, step):
        st = (self.raw.get("steps") or {}).get(step) or {}
        m = st.get("mode") or step_def(step).get("mode", "factory")
        if m not in ("factory", "human", "off"):
            raise ConfigError(f"factory-policy.yaml: step {step} mode '{m}' is not factory|human|off")
        return m

    def model(self, step):
        return (self.raw.get("models") or {}).get(step) or {}
