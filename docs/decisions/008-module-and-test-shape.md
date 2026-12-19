# 008 — Module and test shape: `include` parts, SRFI 64 kit, generators

**Module split by `include`.** The three largest files (`presentation/view.scm`
37 KB, `rules/pipeline.scm` 32 KB, `conductor/ai.scm` 29 KB) are now thin
fronts that `include` parts beside them:

- `presentation/view.scm` → `view/{layout,board,panels,screens,duel}.scm`
- `rules/pipeline.scm` → `pipeline/{gates,probes,arrows,garbage,gravity,commands}.scm`
  (library `include` declarations, resolved against `scheme/rules/`)
- `conductor/ai.scm` → `ai/{search,score,steer,step}.scm`

`include` is textual inclusion in the same scope — macros included — so the
parts share one namespace and nothing needed re-exporting. Every part is at
most ~15 KB. The host-free fence in `tests/test_scheme.py` now walks pure
directories with `rglob("*.scm")`, so a part in a subdirectory is scanned like
any other module. **Why:** a 700-line file is where a reader loses the thread;
a named part is a table of contents the loader enforces.

**The test kit is SRFI 64-first.** `tests/scm/testkit.scm` drives
`(srfi 64)`: `tk-check-equal!` is `test-equal` (the runner prints the diff),
`tk-assert-true!` is `test-assert`, `tk-section` opens a `test-begin` banner,
and `tk-report!` raises on the runner's fail count so the pytest bootstrap's
"a clean load is the green light" contract still holds. The suites keep
two-line `tk-check`/`tk-assert` sugar locally (a macro does not cross a
`load` boundary in this loader). Refusal tests in `domain-tests.scm` are
`test-error` with a predicate over the named reason (`refuses?`), not
`guard`-and-compare.

**Seeded matches as generators.** `self-play-tests.scm` reads its match
sequences lazily: `lock-stream` + `state-after` for the style sweep,
`duel-rounds` + `generator-find` for a duel, `generator-fold` over a
`list->generator` of seeds. No hand-rolled loop counters; the generator is
the sequence.
