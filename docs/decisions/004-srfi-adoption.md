# 004 — Which SRFIs the project uses, and which it deliberately does not

**Used, and where.** SRFI 1 (folds over grids and journals), 26 (`cut`),
28 (`format`), 64 (the test kit), 88 (keywords), 89 (`define*`), 125
(locale hash table), 152 (`string-join`, `string-prefix?`), 158 + 190
(generators/coroutines — the AI search), 197 (`chain` in one-shot
pipelines only), 241 (`match`). **Added with the guardrails (shslisp 0.3.3):** 145 (`assume`, available to the game's top-level code through the DSL profile), 194 + 252 (the property suite, `tests/scm/property-tests.scm`).

**Not used, on purpose.**
- **SRFI 160 homogeneous vectors** — the domain's profiles are 10-element
  exact-integer vectors; f64vectors would lose exactness and add a second
  `vector-ref` family for no interpreter gain.
- **SRFI 18 for parallelism** — the scheduler is a single cooperative
  baton; no speedup, and the host's SDL loop must stay on the main fiber.
- **SRFI 197 `chain` in hot paths** — a `chain` step pays its macro
  expansion on every call (~0.7 ms against ~0.03 ms of plain arithmetic in
  the per-cell pixel math).
- **SRFI 226** — not used at all. A prompt was the frame's batch abort for a
  while, but in shslisp 0.3.2 `call-with-continuation-prompt`
  runs its thunk on a fresh Python thread (the cooperative fiber), and SDL
  requires the window's video calls on the thread that created the window:
  the window went "Not Responding". The batch abort is a raised sentinel
  again (decision 009); continuations/prompts stay an edge tool that this
  edge cannot use.
- **`delay` / `force` / `memoize` for the hot caches** — memoize is
  unbounded; the caches that need a bound (board rects, heights, fit
  sizes) keep their own capacities.

**Trap recorded.** SRFI 152's `string-prefix?` is `(string-prefix? prefix s)`;
the prelude's is `(string-prefix? s prefix)`. Import the SRFI explicitly
where the order matters.
