# tests/conftest.py — the pytest bootstrap's one global knob.
#
# The Scheme exhaustiveness lint runs at a form's first evaluation: a
# `variant-match` over a declared union that omits a tag warns, and with
# `SHS_LINT=strict` a partial match with no `else` raises at load. The
# suites run with it on, so a forgotten case is a red load, not a silent
# fallthrough (docs/risks.md R-07). `setdefault` keeps an explicit env
# choice; the CI workflow sets the same value for both jobs.

import os

os.environ.setdefault("SHS_LINT", "strict")
