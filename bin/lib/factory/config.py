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


def glob_match(relpath, globs):
    """The guards' glob semantics (one implementation, in guards/lib/common.py)."""
    sys.path.insert(0, os.path.join(FACTORY, "guards", "lib"))
    from common import glob_match as gm  # noqa: E402
    return gm(relpath, globs)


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
_ROW = re.compile(r"^\|\s*`([^`]+)`\s*\|\s*`([^`]+)`\s*\|")


def parse_labels_doc(text):
    """Map factory status → label string from the workspace labels doc's table rows
    (`| \\`status\\` | \\`label\\` |`). Unmapped statuses use the factory default."""
    found = {}
    for line in text.splitlines():
        m = _ROW.match(line.strip())
        if m:
            found[m.group(1).strip()] = m.group(2).strip()
    labels = {}
    for st in all_statuses():
        if st == "none":
            continue
        labels[st] = found.get(st, DEFAULT_LABELS.get(st, st))
    for size in steps_config()["sizes"]:
        labels["size:" + size] = found.get(size, "size:" + size)
    return labels, found


# ---------------------------------------------------------------- workspace

class Workspace:
    def __init__(self, path):
        self.path = os.path.realpath(path)
        self.repos_yaml = load_yaml(os.path.join(self.path, "repos.yaml"))
        self.name = os.path.basename(self.path)
        self.product = self.repos_yaml.get("product") or self.name
        agents = self.repos_yaml.get("agents") or {}
        self.labels_doc = os.path.join(self.path, agents.get("labels") or "docs/agents/triage-labels.md")
        self.tracker_doc = os.path.join(self.path, agents.get("issue_tracker") or "docs/agents/issue-tracker.md")
        text = open(self.labels_doc).read() if os.path.isfile(self.labels_doc) else ""
        self.labels, self.mapped = parse_labels_doc(text)
        self.status_of_label = {v: k for k, v in self.labels.items() if not k.startswith("size:")}
        self.size_of_label = {v: k[5:] for k, v in self.labels.items() if k.startswith("size:")}
        pol_path = os.path.join(self.path, "factory-policy.yaml")
        self.policy_raw = load_yaml(pol_path) if os.path.isfile(pol_path) else {}
        self.policy = Policy(self.policy_raw)

    @classmethod
    def for_product(cls, product):
        p = os.path.join(products_dir(), product)
        if not os.path.isfile(os.path.join(p, "repos.yaml")):
            raise ConfigError(f"no workspace at {p} (run bin/bootstrap.sh first)")
        return cls(p)

    @property
    def tracker_cfg(self):
        return self.repos_yaml.get("tracker") or {}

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
