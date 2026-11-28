#!/usr/bin/env python3
"""globmatch.py <relpath> <glob>...: exit 0 if any glob matches."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import glob_match  # noqa: E402

sys.exit(0 if glob_match(sys.argv[1], sys.argv[2:]) else 1)
