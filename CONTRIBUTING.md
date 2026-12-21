# How to read this repo (and how to change it)

The game is ~6,900 lines of Scheme under `scheme/`, a thin pygame host under
`host/`, and a lot of writing about both. Nobody reads it top to bottom; this
page is the map.

## The reading order

1. **`README.md`** — what the game is, how to run it, the seam.
2. **[`docs/tutorial/README.md`](docs/tutorial/README.md)** — 27 chapters with
   a **reading-path table** at the top (30 minutes / half a day / a weekend /
   "just the Scheme" / "porting to Racket"). Start there, not here.
3. **[`docs/glossary.md`](docs/glossary.md)** — the vocabulary: the railway,
   the well, the journal, the rail, the leash, the conductor, the seam.
4. **[`docs/decisions/`](docs/decisions/README.md)** — ten short records of
   choices the code makes on purpose (and the traps: argument order,
   `eq?` vs `equal?` on tagged values, prompts vs SDL's main thread).
5. **[`docs/design-patterns.md`](docs/design-patterns.md)** — the GoF
   catalogue, pattern by pattern: what an OOP team would write and what this
   codebase does instead. Coming from Java/C#/C++, read this after the
   glossary.
6. **[`docs/risks.md`](docs/risks.md)** — the Lisp-curse risks: the dialect's
   remedy and what remains of it.
7. **`scheme/`** — read the pure core first (`domain/`, `rules/`, `content/`,
   `versus/`), then the edge (`conductor/`, `presentation/`).

## Running it

```
python -m host                                    # the game, windowed
python -m host --headless --frames 900 --autostart --mode sprint --seed 7 --ai
python -m pytest tests/ -m "not slow" -q          # the fast loop (~90 s)
python -m pytest tests/ -q                        # everything (~11 min)
```

The `slow` marker covers the whole-match walks (`test_self_play_matches`,
`test_gameplay_behavior`, `test_shell_transitions`), `test_run_all_orchestrates_every_suite`,
the three painter benchmarks in `tests/test_scheme.py`, and all of
`tests/test_host_smoke.py` — 19 tests; the rest is the fast loop.

## The rules the code keeps

These are not style preferences — tests enforce most of them:

- **The seam is a closed list.** Host primitives are named once, in
  `PygameHost.primitives()`; `tests/test_kernel_and_fences.py` pins the set
  against the fake host. Add a primitive in both hosts, or not at all.
- **Pure contexts stay pure.** `scheme/{core,domain,rules,content,policies,versus}`
  may import `(scheme base)`, SRFIs, each other and `(tetris result)` — never
  a painter, a speaker, or the clock. `tests/test_scheme.py`'s fence fails if
  one does. `domain/` may not import `(tetris rules)`.
- **One vocabulary per closed set.** Phases, events, refusals, commands,
  modes, screens, menu actions, sides, drop kinds, search phases, popup kinds,
  origins and duel winners are `define-variant`s; every dispatch is a
  `variant-match`. A new case is a loud failure everywhere it must be handled
  — and the load-time lint runs with the suites and CI (`SHS_LINT=strict` in
  `tests/conftest.py` and the workflow), so a complete matcher that misses a
  case is a red load, not a silent fallthrough. Keep the `else` only where the
  matcher is partial by intent.
- **Values, not state.** A game, a duel, a menu, a bag, a plan are values;
  `-with` updaters (`game-with`, `config-with`, `duel-with-left`) answer new
  ones. Mutation lives at the edge (the effects rail, the view caches, the
  conductor's session globals).
- **The journal is data.** Rules journal facts (`(cleared rows b2b?)`,
  `(dropped d)`), the edge drains them once and turns them into sound and
  light. Nothing else invents events.
- **Refusals are data.** `(err (wall))`, not an exception. Conditions are for
  programmer errors and for the player's options (`(raise (list "unknown mode"
  …))`).
- **Every `!` is a side effect.** No hidden mutation.
- **Contracts at the boundary.** The pure core's boundary functions — nine of
  them: `board-place`, `pressure`, `placement-score`, the two landing probes,
  `bag-peek`, `receive-garbage`, `director-pace`, `leash-throttle` — carry
  `requires` / `ensures` (`(tetris contract)` + the `define/contract` snippet
  in `core/contract/macro.scm`). A violation is a named condition — a bug
  report; the suites run with `contracts-enabled?` on, a measured run may
  `parameterize` it off.
- **Macros are the last resort.** `define/contract` is the only `define-*`
  the game's libraries add (`core/contract/macro.scm`); `define-variant` is
  the interpreter's. A new macro needs a reason a function cannot serve, a
  decision record, and a chapter-26-style explanation of what it expands to
  (`docs/risks.md` R-05).
- **Tests are the spec.** A behaviour worth keeping gets a test in
  `tests/scm/` (Scheme, via the fake host) or `tests/` (Python, via the real
  host); a law that should hold for *all* inputs is a property in
  `tests/scm/property-tests.scm` (the game value's invariant included); the
  tutorial's code blocks are parsed by `tests/test_tutorial_snippets.py`, so
  a stale snippet fails CI; `tests/test_export_scan.py` fails on an export
  nothing uses.

## Adding a feature — the checklist

1. **Pure first.** Put the rule in `domain/` or `rules/` as a value → value
   function; test it in `tests/scm/domain-tests.scm`.
2. **A fact if the edge must see it.** Add the case to the `event` variant in
   `domain/game.scm`; the matchers over events (`conductor/effects.scm`,
   `versus/duel.scm`) are where it becomes sound or light.
3. **Edge last.** `conductor/` owns screens, keys, the session; `presentation/`
   paints. Keep the fence: no host name in the pure tree.
4. **Write it down** if the choice was a choice: a short record in
   `docs/decisions/` (see the existing ten for the shape).
5. **Keep the docs true.** If you rename or remove an identifier, the tutorial
   snippet test will tell you which chapter quotes it.

## Notes

- `*.local.md` files are **local-only** working notes and stay out of git
  (`.gitignore`); the durable record is `docs/decisions/`, `docs/risks.md`
  and the tutorial.
- The interpreter (`shslisp`) is a separate repository, pinned to the `v0.3.3`
  tag in `requirements.txt` (which `requirements-dev.txt` pulls in).
  `docs/tutorial/25-the-dialect.md` says exactly which forms are R7RS, which
  are SRFIs, and which are shslisp's own.
