"""Which account the factory acts as (D §3). With FACTORY_GH_TOKEN set, the worker, the supervisor, the
tracker adapter and the agents they start use that token (a bot account's or an App installation's)
instead of the person's own `gh` login."""
import os


def apply():
    token = os.environ.pop("FACTORY_GH_TOKEN", None)
    if token:
        os.environ["GH_TOKEN"] = token
