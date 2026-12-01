"""The product catalog: products/catalog.yaml, machine-local and git-ignored.

It says which onboarded products the factory works on. The flag is opt-in: a product that is
missing from the catalog, or has `enabled: false`, is left alone, and so is every product when
the catalog itself is missing. Change it with bin/factory-catalog, not by hand.
"""
import os
import re
import shutil
import subprocess

from . import config

NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
TEMPLATE = os.path.join(config.FACTORY, "templates", "products-catalog.yaml")


def path():
    return os.path.join(config.products_dir(), "catalog.yaml")


def load():
    """{product: {"enabled": bool, "note": str}}; empty when there is no catalog."""
    p = path()
    if not os.path.isfile(p):
        return {}
    data = config.load_yaml(p)
    out = {}
    for name, entry in ((data or {}).get("products") or {}).items():
        entry = entry if isinstance(entry, dict) else {}
        out[str(name)] = {"enabled": entry.get("enabled") is True, "note": entry.get("note") or ""}
    return out


def enabled(product):
    return load().get(product, {}).get("enabled", False)


def disabled_reason(product):
    """Why the factory leaves this product alone, or None when it is enabled."""
    if enabled(product):
        return None
    how = f"run bin/factory-catalog enable {product}"
    if not os.path.isfile(path()):
        return f"product '{product}' is not enabled: there is no {path()} ({how})"
    return f"product '{product}' is disabled in {path()} ({how})"


def set_enabled(product, on, note=None):
    if not NAME.match(product or ""):
        raise config.ConfigError(f"invalid product name '{product}' (letters, digits, . _ - only)")
    p = path()
    if not os.path.isfile(p):
        os.makedirs(os.path.dirname(p), exist_ok=True)
        shutil.copyfile(TEMPLATE, p)
    expr = ".products[strenv(P)].enabled = (strenv(V) == \"true\")"
    env = dict(os.environ, P=product, V="true" if on else "false")
    if note is not None:
        expr += " | .products[strenv(P)].note = strenv(N)"
        env["N"] = note
    expr += " | .products style=\"\" | .products[] style=\"\""   # block style, whatever the file had
    r = subprocess.run(["yq", "-i", expr, p], capture_output=True, text=True, env=env)
    if r.returncode != 0:
        raise config.ConfigError(f"could not update {p}: {r.stderr.strip()}")


def rows():
    """Every product folder and catalog entry: name, onboarded, enabled, factory_version, note."""
    d = config.products_dir()
    cat = load()
    names = set(cat)
    if os.path.isdir(d):
        names |= {n for n in os.listdir(d) if os.path.isdir(os.path.join(d, n)) and not n.startswith(".")}
    out = []
    for n in sorted(names):
        ws = os.path.join(d, n)
        onb = config.onboarded(ws)
        ver = ""
        if onb:
            try:
                ver = str(config.load_yaml(config.factory_file(ws, "repos.yaml")).get("factory_version") or "")
            except config.ConfigError:
                ver = "?"
        e = cat.get(n, {})
        out.append({"product": n, "onboarded": onb, "enabled": e.get("enabled", False),
                    "factory_version": ver, "note": e.get("note", ""), "present": os.path.isdir(ws)})
    return out
