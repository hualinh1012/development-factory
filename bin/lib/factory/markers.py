"""Factory markers in ticket and PR comments (C-data §4): `<!-- factory:<kind> key=value … -->` and
`<!-- factory:report {json} -->`.

Markers that steer the pipeline (report, release, verdict, blocked-by) are written by the worker
and signed with HMAC-SHA256 over their content when FACTORY_SIGNING_KEY is set. Agents never hold
that key, so they cannot forge a verdict or reset a counter. Readers that make decisions call
`trusted()`, which accepts unsigned markers only when the product runs without a key.
"""
import hashlib
import hmac
import json
import os
import re

_KV = re.compile(r"<!--\s*factory:([a-z][a-z0-9-]*)\s+(.*?)\s*-->", re.S)
_PAIR = re.compile(r'([a-z_]+)=("(?:[^"\\]|\\.)*"|\S*)')


def _key():
    k = os.environ.get("FACTORY_SIGNING_KEY", "")
    return k.encode() if k else None


def _verify_keys():
    """The current key, and during a rotation the one before it. Only the current key signs."""
    old = os.environ.get("FACTORY_SIGNING_KEY_OLD", "")
    return [k for k in (_key(), old.encode() if old and _key() else None) if k]


def _sign(kind, payload, key=None):
    key = key or _key()
    if not key:
        return None
    return hmac.new(key, f"{kind}\n{payload}".encode(), hashlib.sha256).hexdigest()[:32]


def fmt(kind, **fields):
    """Key=value marker. Values with spaces are JSON-quoted."""
    parts = []
    for k, v in fields.items():
        if v is None:
            continue
        v = ",".join(str(x) for x in v) if isinstance(v, (list, tuple)) else str(v)
        quote = not v or re.search(r'[\s"]', v)
        parts.append(f"{k}={json.dumps(v) if quote else v}")
    payload = " ".join(parts)
    sig = _sign(kind, payload)
    return f"<!-- factory:{kind} {payload}{' sig=' + sig if sig else ''} -->"


def fmt_json(kind, data):
    # `>` escaped so text in the data can't end the HTML comment early
    payload = json.dumps(data, separators=(",", ":"), sort_keys=True).replace(">", "\\u003e")
    sig = _sign(kind, payload)
    return f"<!-- factory:{kind} {payload}{' sig=' + sig if sig else ''} -->"


class Marker(dict):
    def __init__(self, kind, data, signed, valid, comment=None):
        super().__init__(data)
        self.kind, self.signed, self.valid, self.comment = kind, signed, valid, comment

    def trusted(self):
        """Signed with the current key, or no key is configured and the marker is unsigned."""
        return self.valid if _key() else not self.signed


def parse(text, comment=None):
    out = []
    for m in _KV.finditer(text or ""):
        kind, body = m.group(1), m.group(2)
        sig = None
        sm = re.search(r"\s+sig=([0-9a-f]+)$", body)
        if sm:
            sig, body = sm.group(1), body[:sm.start()]
        if body.startswith("{"):
            try:
                data = json.loads(body)
            except ValueError:
                continue
        else:
            data = {}
            for k, v in _PAIR.findall(body):
                if v.startswith('"'):
                    try:
                        v = json.loads(v)
                    except ValueError:
                        pass
                data[k] = v
        valid = bool(sig) and any(hmac.compare_digest(sig, _sign(kind, body, k)) for k in _verify_keys())
        out.append(Marker(kind, data, bool(sig), valid, comment))
    return out


def in_comments(comments, kind=None, trusted_only=False):
    """All markers in a ticket's comments, oldest first; each carries its comment."""
    res = []
    for c in comments:
        for mk in parse(c.get("body", ""), c):
            if kind and mk.kind != kind:
                continue
            if trusted_only and not mk.trusted():
                continue
            res.append(mk)
    return res
