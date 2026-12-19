# 007 — Optional features not adopted

**Profile JSON stays in Python (SRFI 180).** The profile document is written
by `host/pygame_host.py` (atomic JSON at the platform config dir) and crosses
the seam as a string-keyed alist. Moving the JSON into Scheme would add a
second reader/writer for a document whose only consumer is the edge, and
SRFI 180's arrays-as-vectors / nested-`cons` collapse would have to be
normalised back anyway. Not adopted.

**No attract-mode fiber (SRFI 18).** The title screen stays static. The
scheduler is a single cooperative baton (no parallelism), the host must stay
on the main fiber, and a demo match inside the menu would pay interpreter
steps on every title frame. Optional/P3; not adopted.

**No `parameterize` for locale.** In this build `make-parameter` is a single
global cell (`prelude.scm:450-457`), not fiber-local, so a `parameterize`
that yields inside its extent leaks. The locale stays a module index + hash
table; non-yielding extents only if ever converted.

**Non-goals recorded in the task ledger:** SRFI 160 homogeneous vectors for
the domain, SRFI 18 for parallelism, SRFI 197 `chain` in hot paths, SRFI 226
inside pure libraries, `delay`/`force`/`memoize` for the hot caches,
`cond-expand`/threading macros, `call/cc` where `every`/`find` already exit
early.
